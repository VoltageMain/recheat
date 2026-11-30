const std = @import("std");
const term = @import("term.zig");
const i18n = @import("i18n.zig");
const value = @import("value.zig");
const filter = @import("filter.zig");
const target = @import("target.zig");
const scanner = @import("scanner.zig");
const addresslist = @import("addresslist.zig");
const processlist = @import("processlist.zig");
const cli = @import("cli.zig");

const Field = enum { type, value, op, cmp };
const View = enum { process, scan };

const types = [_]value.Type{ value.Type.byte_, .word, .dword, .qword, .float, .double, .string };
const type_names = [_][]const u8{ "byte", "word", "dword", "qword", "float", "double", "string" };
const ops = [_]filter.Op{
    .exact,           .bigger,           .smaller, .between,
    .bigger_or_equal, .smaller_or_equal, .changed, .unchanged,
    .increased,       .decreased,
};
const op_names = [_][]const u8{
    "exact", "bigger",  "smaller",   "between",   ">=",
    "<=",    "changed", "unchanged", "increased", "decreased",
};

const App = struct {
    allocator: std.mem.Allocator,
    lang: i18n.Lang,
    terminal: term.Terminal,
    screen: term.Screen = .{},
    procs: std.ArrayList(processlist.Proc),
    psel: usize = 0,
    ptop: usize = 0,
    view: View = .process,
    proc: ?target.Process = null,
    ty: value.Type = .dword,
    field: Field = .value,
    value_buf: [64]u8 = @splat(0),
    value_len: usize = 0,
    cmp_buf: [64]u8 = @splat(0),
    cmp_len: usize = 0,
    op_index: usize = 0,
    results: ?scanner.Results = null,
    rscroll: usize = 0,
    list: addresslist.List,
    lscroll: usize = 0,
    tab: enum { results, list } = .results,
    selected: usize = 0,
    status: [256]u8 = @splat(0),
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
        if (app.results) |*r| r.deinit();
        app.list.deinit();
        for (app.procs.items) |p| allocator.free(p.comm);
        app.procs.deinit(allocator);
        if (app.proc) |*p| p.deinit();
    }

    setHint(&app);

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

fn setHint(app: *App) void {
    const key: i18n.Key = if (app.view == .process) .hint_main else .hint_scan;
    const text = i18n.tr(app.lang, key);
    const n = @min(text.len, app.status.len);
    @memcpy(app.status[0..n], text[0..n]);
    app.status_len = n;
}

fn draw(app: *App) void {
    const size = app.terminal.updateSize();
    const s = &app.screen;
    s.clear();
    s.raw("\x1b[2J");
    drawTop(s, app, size.cols);
    const top: u16 = 1;
    const status_row: u16 = if (size.rows >= 3) size.rows - 2 else 0;
    const body_h: u16 = if (status_row > top) status_row - top else 0;
    if (app.view == .process) {
        drawProcesses(s, app, 0, top, size.cols, body_h);
    } else {
        const lwgi = size.cols / 2;
        drawScan(s, app, 0, top, lwgi, body_h);
        drawRight(s, app, lwgi, top, size.cols - lwgi, body_h);
    }
    drawStatus(s, app, status_row, size.cols);
    s.flush();
}

fn paneTitle(s: *term.Screen, app: *App, row: u16, col: u16, w: u16, h: u16, key: i18n.Key, extra: []const u8) void {
    s.box(row, col, w, h);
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

fn drawTop(s: *term.Screen, app: *App, width: u16) void {
    s.bg(.bg_selected);
    s.fg(.bright_white);
    s.bold(true);
    var row_buf: [160]u8 = undefined;
    var line: []const u8 = "recheat " ++ cli.version;
    if (app.proc) |p| {
        line = std.fmt.bufPrint(&row_buf, "recheat " ++ cli.version ++ "   pid {d}   type {s}", .{ p.pid, type_names[typeIndex(app.ty)] }) catch line;
    }
    s.at(0, 0, line);
    var i: u16 = @intCast(line.len);
    while (i < width) : (i += 1) s.raw(" ");
    s.reset();
    s.bold(false);
}

fn typeIndex(ty: value.Type) usize {
    for (types, 0..) |t, idx| {
        if (t.kind == ty.kind and t.signed == ty.signed) return idx;
    }
    return 0;
}

fn drawProcesses(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    paneTitle(s, app, row, col, w, h, .pane_processes, "");
    if (app.procs.items.len == 0) {
        s.at(row + 2, col + 2, i18n.tr(app.lang, .no_process));
        return;
    }
    const list_h: u16 = if (h >= 3) h - 3 else 0;
    if (list_h == 0) return;
    if (app.psel < app.ptop) app.ptop = app.psel;
    if (app.psel >= app.ptop + list_h) app.ptop = app.psel - list_h + 1;

    var i: u16 = 0;
    while (i < list_h) : (i += 1) {
        const idx = app.ptop + i;
        if (idx >= app.procs.items.len) break;
        const p = app.procs.items[idx];
        var buf: [128]u8 = undefined;
        const line = std.fmt.bufPrint(&buf, "{d: >7}  {s}", .{ p.pid, p.comm }) catch p.comm;
        const r = row + 2 + i;
        if (idx == app.psel) {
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

fn drawScan(s: *term.Screen, app: *App, col: u16, row: u16, w: u16, h: u16) void {
    paneTitle(s, app, row, col, w, h, .pane_scan, "");
    if (w < 4 or h < 6) return;
    var buf: [160]u8 = undefined;
    var line_row: u16 = row + 1;

    const ty_line = std.fmt.bufPrint(&buf, "Type:  {s}", .{type_names[typeIndex(app.ty)]}) catch "";
    s.bg(if (app.field == .type) .bg_selected else .bg_panel);
    s.at(line_row, col + 1, ty_line);
    s.reset();
    line_row += 1;

    var vbuf: [160]u8 = undefined;
    const v_line = std.fmt.bufPrint(&vbuf, "Value: {s}", .{app.value_buf[0..app.value_len]}) catch "";
    s.bg(if (app.field == .value) .bg_selected else .bg_panel);
    s.at(line_row, col + 1, v_line);
    s.reset();
    line_row += 1;

    const o_line = std.fmt.bufPrint(&buf, "Next:  {s}", .{op_names[app.op_index]}) catch "";
    s.bg(if (app.field == .op) .bg_selected else .bg_panel);
    s.at(line_row, col + 1, o_line);
    s.reset();
    line_row += 1;

    var cbuf: [160]u8 = undefined;
    const c_line = std.fmt.bufPrint(&cbuf, "Arg:   {s}", .{app.cmp_buf[0..app.cmp_len]}) catch "";
    s.bg(if (app.field == .cmp) .bg_selected else .bg_panel);
    s.at(line_row, col + 1, c_line);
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
    paneTitle(s, app, row, col, w, h, .tab_results, "");
    if (h < 5 or w < 10) return;
    var b: [96]u8 = undefined;
    if (app.results) |r| {
        const head = std.fmt.bufPrint(&b, "{d} results   [Tab] switch", .{r.count()}) catch "";
        s.fg(.dim);
        s.at(row + 1, col + 1, head);
        s.reset();

        const vis: u16 = h - 4;
        const total = @min(r.count(), app.rscroll + vis);
        var i: usize = app.rscroll;
        var line_row: u16 = row + 2;
        while (i < total) : (i += 1) {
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
    paneTitle(s, app, row, col, w, h, .tab_list, "");
    if (h < 5 or w < 10) return;
    var b: [96]u8 = undefined;
    const head = std.fmt.bufPrint(&b, "{d} entries   [Tab] switch", .{app.list.count()}) catch "";
    s.fg(.dim);
    s.at(row + 1, col + 1, head);
    s.reset();

    const vis: u16 = if (h >= 5) h - 4 else 0;
    const total_n = app.list.count();
    const total = @min(total_n, app.lscroll + vis);
    var i: usize = app.lscroll;
    var line_row: u16 = row + 2;
    while (i < total) : (i += 1) {
        const e = app.list.entry(i) orelse continue;
        var vb: [40]u8 = undefined;
        const vs: []const u8 = if (app.list.readValue(i, &app.proc.?)) |v| value.format(v, &vb) else "?";
        const fz: []const u8 = if (e.frozen) " *" else "  ";
        var lb: [128]u8 = undefined;
        const line = std.fmt.bufPrint(&lb, "{d: >4} 0x{x} {s}{s}", .{ i, e.addr, vs, fz }) catch "";
        if (i == app.selected) {
            s.bg(.bg_selected);
            s.fg(.bright_white);
        }
        s.at(line_row, col + 1, line);
        if (i == app.selected) s.reset();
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

fn handle(app: *App, key: term.Key) bool {
    switch (key) {
        .char => |c| return handleChar(app, c),
        .ctrl => |c| return !(c == 3 or c == 4),
        .escape => return app.view == .process,
        .enter => _ = act(app),
        .up => move(app, -1),
        .down => move(app, 1),
        .page_up => move(app, -12),
        .page_down => move(app, 12),
        .tab => nextField(app),
        .backspace => backspace(app),
        else => {},
    }
    return true;
}

fn handleChar(app: *App, c: u8) bool {
    if (app.view == .process) {
        switch (c) {
            'q' => return false,
            'j' => move(app, 1),
            'k' => move(app, -1),
            else => {},
        }
        return true;
    }
    switch (c) {
        'q' => return false,
        'j' => move(app, 1),
        'k' => move(app, -1),
        'a' => addResults(app),
        'f' => freezeSelected(app),
        'w' => setSelected(app),
        't' => toggleTab(app),
        else => typeChar(app, c),
    }
    return true;
}

fn act(app: *App) bool {
    if (app.view == .process) {
        if (app.procs.items.len == 0) return true;
        const p = app.procs.items[app.psel];
        app.proc = target.Process.byPid(app.allocator, p.pid) catch {
            setStatus(app, "open failed", .{});
            return true;
        };
        app.view = .scan;
        app.field = .value;
        setStatus(app, "attached {d}", .{p.pid});
        return true;
    }
    switch (app.field) {
        .type => {
            var idx = typeIndex(app.ty);
            idx = (idx + 1) % types.len;
            app.ty = types[idx];
        },
        .op => {
            if (app.op_index + 1 < ops.len) app.op_index += 1 else app.op_index = 0;
        },
        .value => {},
        .cmp => {},
    }
    return true;
}

fn move(app: *App, delta: isize) void {
    if (app.view == .process) {
        const n: isize = @intCast(app.procs.items.len);
        if (n == 0) return;
        var v: isize = @intCast(app.psel);
        v = @max(0, @min(n - 1, v + delta));
        app.psel = @intCast(v);
        return;
    }
    const total: isize = switch (app.tab) {
        .results => if (app.results) |r| @as(isize, @intCast(r.count())) else 0,
        .list => @as(isize, @intCast(app.list.count())),
    };
    if (total == 0) return;
    switch (app.tab) {
        .results => {
            var v: isize = @intCast(app.rscroll);
            v = @max(0, @min(total - 1, v + delta));
            app.rscroll = @intCast(v);
        },
        .list => {
            var v: isize = @intCast(app.selected);
            v = @max(0, @min(total - 1, v + delta));
            app.selected = @intCast(v);
        },
    }
}

fn nextField(app: *App) void {
    if (app.view == .process) return;
    app.field = switch (app.field) {
        .type => .value,
        .value => .op,
        .op => .cmp,
        .cmp => .type,
    };
}

fn toggleTab(app: *App) void {
    if (app.view != .scan) return;
    app.tab = switch (app.tab) {
        .results => .list,
        .list => .results,
    };
}

fn backspace(app: *App) void {
    if (app.view != .scan) return;
    switch (app.field) {
        .type, .op => {},
        .value => if (app.value_len > 0) {
            app.value_len -= 1;
        },
        .cmp => if (app.cmp_len > 0) {
            app.cmp_len -= 1;
        },
    }
}

fn typeChar(app: *App, c: u8) void {
    if (app.view != .scan) return;
    switch (app.field) {
        .type, .op => {},
        .value => if (app.value_len < app.value_buf.len) {
            app.value_buf[app.value_len] = c;
            app.value_len += 1;
        },
        .cmp => if (app.cmp_len < app.cmp_buf.len) {
            app.cmp_buf[app.cmp_len] = c;
            app.cmp_len += 1;
        },
    }
}

fn addResults(app: *App) void {
    if (app.results) |r| {
        const lim = @min(r.count(), 4096);
        for (r.addrs.items[0..lim]) |addr| app.list.add(addr, r.val_type) catch continue;
        setStatus(app, "added {d} addresses ({d} total)", .{ lim, app.list.count() });
        app.tab = .list;
    } else {
        setStatus(app, "no results", .{});
    }
}

fn freezeSelected(app: *App) void {
    if (app.view != .scan or app.tab != .list) return;
    if (app.list.count() == 0) return;
    if (app.proc == null) return;
    app.list.freeze(&app.proc.?, app.selected) catch {
        setStatus(app, "freeze failed", .{});
        return;
    };
    app.list.ensureFreezer(app.proc.?.pid) catch {
        setStatus(app, "freezer start failed", .{});
        return;
    };
    setStatus(app, "frozen {d}", .{app.selected});
}

fn setSelected(app: *App) void {
    _ = app;
}
