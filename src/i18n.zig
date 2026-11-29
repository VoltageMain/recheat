const std = @import("std");

pub const Lang = enum { en, ru };

pub const Key = enum {
    usage_title,
    usage_body,
    pane_processes,
    pane_scan,
    pane_addresses,
    tab_results,
    tab_list,
    scan_first,
    scan_next,
    scan_unknown,
    hdr_value_type,
    hdr_value,
    hdr_addr,
    hdr_type,
    hdr_cur,
    hdr_desc,
    hint_main,
    hint_scan,
    no_process,
    help_title,
};

pub fn resolve(name: ?[]const u8) Lang {
    const chosen = name orelse return .en;
    if (std.mem.startsWith(u8, chosen, "ru")) return .ru;
    return .en;
}

pub fn tr(lang: Lang, key: Key) []const u8 {
    return switch (lang) {
        .en => enTable(key),
        .ru => ruTable(key),
    };
}

fn enTable(key: Key) []const u8 {
    return switch (key) {
        .usage_title => "recheat - Cheat Engine alternative for Linux",
        .usage_body => "usage: recheat [options]",
        .pane_processes => "Processes",
        .pane_scan => "Scan",
        .pane_addresses => "Address List",
        .tab_results => "Results",
        .tab_list => "Address List",
        .scan_first => "First Scan",
        .scan_next => "Next Scan",
        .scan_unknown => "Unknown",
        .hdr_value_type => "Type",
        .hdr_value => "Value",
        .hdr_addr => "Address",
        .hdr_type => "Type",
        .hdr_cur => "Current",
        .hdr_desc => "Description",
        .hint_main => "up/down move  enter attach  tab pane  q quit",
        .hint_scan => "tab field  up/down value  enter act  a add  f freeze  q quit",
        .no_process => "no process",
        .help_title => "Help",
    };
}

fn ruTable(key: Key) []const u8 {
    return switch (key) {
        .usage_title => "recheat - аналог Cheat Engine для Linux",
        .usage_body => "использование: recheat [опции]",
        .pane_processes => "Процессы",
        .pane_scan => "Скан",
        .pane_addresses => "Список адресов",
        .tab_results => "Результаты",
        .tab_list => "Список адресов",
        .scan_first => "Первый скан",
        .scan_next => "Следующий скан",
        .scan_unknown => "Неизвестно",
        .hdr_value_type => "Тип",
        .hdr_value => "Значение",
        .hdr_addr => "Адрес",
        .hdr_type => "Тип",
        .hdr_cur => "Текущее",
        .hdr_desc => "Описание",
        .hint_main => "вверх/вниз выбор  enter захват  tab панель  q выход",
        .hint_scan => "tab поле  вверх/вниз значение  enter действие  a добавить  f заморозка  q выход",
        .no_process => "нет процесса",
        .help_title => "Справка",
    };
}
