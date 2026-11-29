const std = @import("std");
const term = @import("term.zig");
const i18n = @import("i18n.zig");
const value = @import("value.zig");
const filter = @import("filter.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");
const addresslist = @import("addresslist.zig");
const processlist = @import("processlist.zig");
const freezer = @import("freezer.zig");

const Field = enum { type, value, cmp };

const App = struct {
    allocator: std.mem.Allocator,
    lang: i18n.Lang,
    terminal: term.Terminal,
    screen: term.Screen = .{},

    procs: std.ArrayList(processlist.Proc),
    sel: usize = 0,
    top: usize = 0,

    mode: enum { select, work } = .select,
    proc: ?target.Process = null,
    ty: value.Type = .i32,

    scan_value: [64]u8 = std.mem.zeroes([64]u8),
    scan_value_len: usize = 0,
    cmp_value: [64]u8 = std.mem.zeroes([64]u8),
    cmp_value_len: usize = 0,
    field: Field = .value,
    cmp: filter.Compare = .eq,

    results: ?scanner.Results = null,
    results_scroll: usize = 0,
    list: addresslist.List,
    list_scroll: usize = 0,
    tab: enum { results, list } = .results,

    freezer: ?freezer.Handle = null,
    status: [256]u8 = std.mem.zeroes([256]u8),
    status_len: usize = 0,
};

pub fn run(lang: i18n.Lang) !void {
    const allocator = std.heap.page_allocator;
    var t = try term.Terminal.init();
    defer t.deinit();
    t.enterAlternate();
    defer t.leaveAlternate();

    const procs = try processlist.list(allocator);

    var app = App{
        .allocator = allocator,
        .lang = lang,
        .terminal = t,
        .procs = procs,
        .list = addresslist.List.init(allocator),
    };
    defer {
        for (app.procs.items) |p| allocator.free(p.comm);
        app.procs.deinit(allocator);
        app.list.deinit();
        if (app.results) |*r| r.deinit();
        if (app.freezer) |*f| f.stop();
        if (app.proc) |*p| p.deinit();
    }

    setStatusStr(&app, i18n.tr(lang, .hint_main));

    while (true) {
        draw(&app);
        const key = app.terminal.readKey();
        if (!handle(&app, key)) break;
    }
}

fn setStatus(app: *App, comptime fmt: []const u8, args: anytype) void {
    const s = std.fmt.bufPrint(&app.status, fmt, args) catch return;
    app.status_len = s.len;
}

fn setStatusStr(app: *App, text: []const u8) void {
    const n = @min(text.len, app.status.len);
    @memcpy(app.status[0..n], text[0..n]);
    app.status_len = n;
}

fn draw(app: *App) void {
    const size = app.terminal.updateSize();
    const s = &app.screen;
    s.clear();

    const width: u16 = size.cols;
    const height: u16 = size.rows;

    s.raw("\x1b[2J");

    drawTop(s, app, width);

    const body_top: u16 = 1;
    const status_row = height -| 2;
    const body_h = status_row - body_top;

    if (app.mode == .select) {
        drawProcesses(s, app, 0, body_top, width, body_h);
    } else {
        const left_w = width / 2;
        drawScan(s, app, 0, body_top, left_w, body_h);
        drawRight(s, app, left_w, body_top, width - left_w, body_h);
    }

    drawStatus(s, app, status_row, width);
    s.flush();
}

fn drawTop(s: *term.Screen, app: *App, width: u16) void {
    s.bg(.bg_selected);
    s.fg(.bright_white);
    s.bold(true);
    var row_buf: [128]u8 = undefined;
    var line: []const u8 = "recheat 0.2.0";
    if (app.proc) |p| {
        line = std.fmt.bufPrint(&row_buf, "recheat 0.2.0   pid {d} {s}   type {s}", .{ p.pid, i18n.tr(app.lang, .pane_scan), app.ty.name() }) catch line;
    }
    s.at(0, 0, line);
    var i: u16 = @intCast(line.len);
    while (i < width) : (i += 1) s.raw(" ");
    s.reset();
    s.bold(false);
}

fn paneTitle(s: *term.Screen, app: *App, row: u16, col: u16, w: u16, key: i18n.Key, extra: []const u8) void {
    s.box(row, col, w, 2);
    s.bg(.bg_panel);
    s.fg(.bright_white);
    var buf: [96]u8 = undefined;
    const title = if (extra.len > 0)
        std.fmt.bufPrint(&buf, " {s} {s} ", .{ i18n.tr(app.lang, key), extra }) catch extra
    else
        std.fmt.bufPrint(&buf, " {s} ", .{i18n.tr(app.lang, key)}) catch "";
    s.at(row, col + 2, title);
    s.reset();
}

fn drawProcesses(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    paneTitle(s, app, row, col, w, .pane_processes, "");
    if (app.procs.items.len == 0) {
        s.at(row + 1, col + 2, i18n.tr(app.lang, .no_process));
        return;
    }
    const list_h: u16 = if (h >= 3) h - 2 else 0;
    if (list_h == 0) return;
    if (app.sel < app.top) app.top = app.sel;
    if (app.sel >= app.top + list_h) app.top = app.sel - list_h + 1;

    var i: u16 = 0;
    while (i < list_h) : (i += 1) {
        const idx = app.top + i;
        if (idx >= app.procs.items.len) break;
        const p = app.procs.items[idx];
        var buf: [128]u8 = undefined;
        const line = std.fmt.bufPrint(&buf, "{d: >7}  {s}", .{ p.pid, p.comm }) catch p.comm;
        const r = row + 1 + i;
        if (idx == app.sel) {
            s.bg(.bg_selected);
            s.fg(.bright_white);
            s.at(r, col + 1, line);
            var pad: u16 = @intCast(line.len);
            while (pad < w - 2) : (pad += 1) s.raw(" ");
            s.reset();
        } else {
            s.at(r, col + 1, line);
        }
    }
}

fn typeNames() []const []const u8 {
    return &[_][]const u8{ "u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64", "f32", "f64" };
}

fn drawScan(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    paneTitle(s, app, row, col, w, .pane_scan, "");
    if (w < 4 or h < 4) return;

    var buf: [128]u8 = undefined;
    const inner = col + 1;

    const ty_line = std.fmt.bufPrint(&buf, "{s}: {s}", .{ i18n.tr(app.lang, .hdr_value_type), app.ty.name() }) catch "";
    s.bg(if (app.field == .type) .bg_selected else .bg_panel);
    s.at(row + 1, inner, ty_line);
    s.reset();

    var vbuf: [96]u8 = undefined;
    const v_line = std.fmt.bufPrint(&vbuf, "{s}: {s}", .{ i18n.tr(app.lang, .hdr_value), app.scan_value[0..app.scan_value_len] }) catch "";
    s.bg(if (app.field == .value) .bg_selected else .bg_panel);
    s.at(row + 2, inner, v_line);
    s.reset();

    var cbuf: [96]u8 = undefined;
    const c_line = std.fmt.bufPrint(&cbuf, "next: {s} {s}", .{ cmpName(app.cmp), app.cmp_value[0..app.cmp_value_len] }) catch "";
    s.bg(if (app.field == .cmp) .bg_selected else .bg_panel);
    s.at(row + 3, inner, c_line);
    s.reset();
}

fn drawRight(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    if (app.tab == .results) {
        drawResults(s, app, col, row, w, h);
    } else {
        drawList(s, app, col, row, w, h);
    }
}

fn drawResults(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    paneTitle(s, app, row, col, w, .tab_results, "");
    if (h < 4 or w < 8) return;
    if (app.results) |*r| {
        var b: [64]u8 = undefined;
        const count = std.fmt.bufPrint(&b, "{d} results   [Tab] switch", .{r.count()}) catch "";
        s.fg(.dim);
        s.at(row + 1, col + 1, count);
        s.reset();

        const vis: u16 = h - 3;
        const total = @min(r.count(), app.results_scroll + vis);
        var i: usize = app.results_scroll;
        var line_row: u16 = row + 2;
        while (i < total and i < r.addrs.items.len) : (i += 1) {
            var ab: [24]u8 = undefined;
            const aline = std.fmt.bufPrint(&ab, "{x:0>16}", .{r.addrs.items[i]}) catch "";
            s.at(line_row, col + 1, aline);
            line_row += 1;
        }
    } else {
        s.fg(.dim);
        s.at(row + 1, col + 1, "no results");
        s.reset();
    }
}

fn drawList(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    paneTitle(s, app, row, col, w, .tab_list, "");
    if (h < 4 or w < 8) return;

    var b: [64]u8 = undefined;
    const count = std.fmt.bufPrint(&b, "{d} entries   [Tab] switch", .{app.list.count()}) catch "";
    s.fg(.dim);
    s.at(row + 1, col + 1, count);
    s.reset();

    const vis: u16 = h - 3;
    const total = @min(app.list.count(), app.list_scroll + vis);
    var i: usize = app.list_scroll;
    var line_row: u16 = row + 2;
    while (i < total) : (i += 1) {
        const e = app.list.entry(i) orelse break;
        var cur_buf: [8]u8 = undefined;
        const cur = app.proc.?.read(e.addr, cur_buf[0..e.ty.size()]) catch 0;
        var vb: [32]u8 = undefined;
        const vs: []const u8 = if (cur == e.ty.size())
            (std.fmt.bufPrint(&vb, "{}", .{e.frozen_val}) catch "?")
        else
            "?";
        var line_buf: [96]u8 = undefined;
        const fz = if (e.frozen) " *" else "  ";
        const line = std.fmt.bufPrint(&line_buf, "{d: >4}: 0x{x}  {s}{s}", .{ i, e.addr, vs, fz }) catch "";
        s.at(line_row, col + 1, line);
        line_row += 1;
    }
}

fn drawStatus(s: *term.Screen, app: *App, row: u16, width: u16) void {
    s.bg(.bg_selected);
    s.fg(.bright_white);
    var i: u16 = 0;
    while (i < width) : (i += 1) s.at(row, i, " ");
    s.at(row, 0, app.status[0..app.status_len]);
    s.reset();
}

fn cmpName(cmp: filter.Compare) []const u8 {
    return switch (cmp) {
        .eq => "eq",
        .ne => "ne",
        .gt => "gt",
        .lt => "lt",
        .ge => "ge",
        .le => "le",
        .changed => "changed",
        .unchanged => "unchanged",
        .increased => "increased",
        .decreased => "decreased",
    };
}

fn handle(app: *App, key: term.Key) bool {
    switch (key) {
        .char => |c| return handleChar(app, c),
        .ctrl => |c| return !(c == 3 or c == 4),
        .escape => return app.mode == .select,
        .enter => handleEnter(app),
        .up => move(app, -1),
        .down => move(app, 1),
        .page_up => move(app, -10),
        .page_down => move(app, 10),
        .tab => nextField(app),
        .backspace => backspace(app),
        else => {},
    }
    return true;
}

fn handleChar(app: *App, c: u8) bool {
    switch (c) {
        'q' => {
            switch (app.mode) {
                .select => return false,
                .work => {
                    if (app.field == .value or app.field == .cmp) return true;
                    return false;
                },
            }
        },
        'a' => addSelected(app),
        'f' => freezeSelected(app),
        't' => toggleTab(app),
        'v' => app.field = .value,
        'c' => app.field = .cmp,
        'x' => app.field = .type,
        else => typeChar(app, c),
    }
    return true;
}

fn handleEnter(app: *App) void {
    if (app.mode == .select) {
        if (app.procs.items.len == 0) return;
        const p = app.procs.items[app.sel];
        app.proc = target.Process.byPid(app.allocator, p.pid) catch |err| {
            setStatus(app, "open failed: {s}", .{@errorName(err)});
            return;
        };
        app.mode = .work;
        app.field = .value;
        setStatus(app, "attached {d}", .{p.pid});
        return;
    }
    switch (app.field) {
        .type => {
            const names = typeNames();
            var idx: usize = 0;
            for (names, 0..) |n, j| {
                if (value.Type.parse(n).? == app.ty) idx = j;
            }
            idx = (idx + 1) % names.len;
            app.ty = value.Type.parse(names[idx]).?;
        },
        .value => doFirstScan(app),
        .cmp => doNextScan(app),
    }
}

fn move(app: *App, delta: isize) void {
    if (app.mode == .select) {
        const n: isize = @intCast(app.procs.items.len);
        if (n == 0) return;
        var v: isize = @intCast(app.sel);
        v += delta;
        if (v < 0) v = 0;
        if (v >= n) v = n - 1;
        app.sel = @intCast(v);
        return;
    }
    const max: isize = switch (app.tab) {
        .results => if (app.results) |r| @as(isize, @intCast(r.count())) - 1 else -1,
        .list => @as(isize, @intCast(app.list.count())) - 1,
    };
    if (max < 0) return;
    var v: isize = switch (app.tab) {
        .results => @intCast(app.results_scroll),
        .list => @intCast(app.list_scroll),
    };
    v += delta;
    if (v < 0) v = 0;
    if (v > max) v = max;
    switch (app.tab) {
        .results => app.results_scroll = @intCast(v),
        .list => app.list_scroll = @intCast(v),
    }
}

fn nextField(app: *App) void {
    if (app.mode == .select) {
        app.field = .value;
        return;
    }
    app.field = switch (app.field) {
        .type => .value,
        .value => .cmp,
        .cmp => .type,
    };
}

fn toggleTab(app: *App) void {
    if (app.mode != .work) return;
    app.tab = switch (app.tab) {
        .results => .list,
        .list => .results,
    };
}

fn typeChar(app: *App, c: u8) void {
    if (app.mode == .select) return;
    switch (app.field) {
        .type => {},
        .value => {
            if (app.scan_value_len < app.scan_value.len) {
                app.scan_value[app.scan_value_len] = c;
                app.scan_value_len += 1;
            }
        },
        .cmp => {
            if (app.cmp_value_len < app.cmp_value.len) {
                app.cmp_value[app.cmp_value_len] = c;
                app.cmp_value_len += 1;
            }
        },
    }
}

fn backspace(app: *App) void {
    if (app.mode != .work) return;
    switch (app.field) {
        .type => {},
        .value => {
            if (app.scan_value_len > 0) app.scan_value_len -= 1;
        },
        .cmp => {
            if (app.cmp_value_len > 0) app.cmp_value_len -= 1;
        },
    }
}

fn doFirstScan(app: *App) void {
    if (app.proc == null) return;
    const text = app.scan_value[0..app.scan_value_len];
    const needle = value.parse(app.ty, text) catch {
        setStatus(app, "bad value '{s}'", .{text});
        return;
    };
    if (app.results) |*r| r.deinit();
    app.results = null;
    app.results_scroll = 0;
    if (app.proc) |*p| {
        app.results = scanner.firstScan(app.allocator, p, app.ty, needle) catch |err| {
            setStatus(app, "scan failed: {s}", .{@errorName(err)});
            return;
        };
    }
    setStatus(app, "first scan: {d} results", .{app.results.?.count()});
}

fn doNextScan(app: *App) void {
    if (app.results == null) {
        setStatus(app, "run first scan", .{});
        return;
    }
    const text = app.cmp_value[0..app.cmp_value_len];
    const operand: ?value.Value = if (filter.needsOperand(app.cmp))
        (value.parse(app.ty, text) catch {
            setStatus(app, "bad value '{s}'", .{text});
            return;
        })
    else
        null;
    if (app.proc == null) return;
    const new_results = scanner.nextScan(app.allocator, &app.proc.?, app.ty, &app.results.?, app.cmp, operand) catch |err| {
        setStatus(app, "next scan failed: {s}", .{@errorName(err)});
        return;
    };
    app.results.?.deinit();
    app.results = new_results;
    setStatus(app, "next scan: {d} results", .{app.results.?.count()});
}

fn setStatusFmt(app: *App, comptime fmt: []const u8, args: anytype) void {
    setStatus(app, fmt, args);
}

fn addSelected(app: *App) void {
    if (app.mode != .work) return;
    if (app.results) |*r| {
        const lim = @min(r.count(), 4096);
        for (r.addrs.items[0..lim]) |addr| {
            app.list.add(addr, app.ty) catch continue;
        }
        setStatus(app, "added {d} to list ({d} total)", .{ lim, app.list.count() });
    } else {
        setStatus(app, "no results to add", .{});
    }
}

fn freezeSelected(app: *App) void {
    if (app.mode != .work) return;
    if (app.tab != .list) {
        setStatus(app, "switch to list [Tab] to freeze", .{});
        return;
    }
    if (app.list.count() == 0) {
        setStatus(app, "list is empty", .{});
        return;
    }
    const idx = app.list_scroll;
    if (app.proc == null) return;
    app.list.freeze(&app.proc.?, idx) catch {
        setStatus(app, "freeze failed", .{});
        return;
    };
    if (app.freezer == null) {
        app.freezer = freezer.start(&app.list, app.proc.?.pid) catch {
            setStatus(app, "freezer start failed", .{});
            return;
        };
    }
    setStatus(app, "frozen entry {d}", .{idx});
}

fn copyAddr(app: *App) void {
    setStatus(app, "copy not implemented", .{});
}

fn saveSession(app: *App) void {
    setStatus(app, "save not implemented", .{});
}
