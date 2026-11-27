//! Repeat and modifier-combo state for the keystroke bubble pipeline.
const std = @import("std");
const keymap = @import("keymap.zig");

pub const isModifier = keymap.isModifier;

pub const max_displayed_keys = 50;
pub const max_combo_codes = 12;
pub const max_modifier_codes = 8;
pub const max_word_chars = 256;

pub const MergeAction = enum { extend, increment, new };

pub const Options = struct {
    separate_duplicate_keys: bool = true,
    combine_modifier_keys: bool = false,
    max_combo_keys: usize = 4,
    max_keys: usize = 5,
    display_timeout_ns: u128 = 2_000_000_000,
    unify_words: bool = false,
    max_word_length: usize = 20,
    backspace_edits_word: bool = false,

    pub fn validate(self: Options) void {
        std.debug.assert(self.max_combo_keys >= 2);
        std.debug.assert(self.max_combo_keys <= max_combo_codes);
        std.debug.assert(self.max_keys >= 1);
        std.debug.assert(self.max_keys <= max_displayed_keys);
        std.debug.assert(self.max_word_length >= 1);
        std.debug.assert(self.max_word_length <= max_word_chars);
    }
};

pub const DisplayedKey = struct {
    keys: [max_combo_codes]u16 = undefined,
    keys_len: usize = 0,
    count: usize = 1,
    last_active_ns: u128 = 0,
    is_held: bool = true,
    extendable: bool = true,
    word: [max_word_chars]u8 = undefined,
    word_len: usize = 0,
    word_count: usize = 0,
    word_last: ?u21 = null,
};

pub const MergeOptions = struct {
    last_keys: []const u16,
    last_extendable: bool,
    current_combo: []const u16,
    held_modifiers: []const u16,
    separate_duplicate_keys: bool,
    combine_modifier_keys: bool,
    max_combo_keys: usize,
};

pub const AddEvent = struct {
    code: u16,
    is_repeat: bool,
    now_ns: u128,
    char: ?u21 = null,
};

pub const RemoveEvent = struct {
    code: u16,
    now_ns: u128,
};

pub fn decideMerge(options: MergeOptions) MergeAction {
    const is_duplicate = std.mem.eql(u16, options.last_keys, options.current_combo);

    var combined_keys: usize = 0;
    for (options.last_keys) |code| {
        if (!isModifier(code)) combined_keys += 1;
    }

    var can_extend = options.combine_modifier_keys and options.last_extendable and
        combined_keys < options.max_combo_keys and options.held_modifiers.len > 0;
    if (can_extend) {
        for (options.held_modifiers) |modifier| {
            if (!containsCode(options.last_keys, modifier)) {
                can_extend = false;
                break;
            }
        }
    }

    if (can_extend) return .extend;
    if (is_duplicate and !options.separate_duplicate_keys) return .increment;
    return .new;
}

fn containsCode(codes: []const u16, code: u16) bool {
    for (codes) |candidate| {
        if (candidate == code) return true;
    }
    return false;
}

fn modifierRank(code: u16) u8 {
    return switch (code) {
        keymap.key_leftctrl, keymap.key_rightctrl => 0,
        keymap.key_leftalt, keymap.key_rightalt => 1,
        keymap.key_leftshift, keymap.key_rightshift => 2,
        keymap.key_leftmeta, keymap.key_rightmeta => 3,
        else => 4,
    };
}

fn isWordSeparator(code: u16) bool {
    return code == keymap.key_space or code == keymap.key_tab;
}

fn isWordBreak(code: u16) bool {
    return isWordSeparator(code) or code == keymap.key_enter or code == keymap.key_kpenter;
}

fn isWordJoiner(codepoint: u21) bool {
    return codepoint == '\'' or codepoint == 0x2019 or codepoint == '-' or codepoint == 0x2010;
}

fn isAlphabeticCodepoint(codepoint: u21) bool {
    if (codepoint > 127) return true;
    return std.ascii.isAlphabetic(@intCast(codepoint));
}

fn canExtendWord(last: ?u21, codepoint: u21) bool {
    if (isAlphabeticCodepoint(codepoint)) return true;
    if (!isWordJoiner(codepoint)) return false;
    if (last) |previous| return isAlphabeticCodepoint(previous);
    return false;
}

fn wordLastCodepoint(text: []const u8) ?u21 {
    if (text.len == 0) return null;
    var start = text.len - 1;
    while (start > 0 and (text[start] & 0xc0) == 0x80) start -= 1;
    return std.unicode.utf8Decode(text[start..]) catch null;
}

pub const Tracker = struct {
    options: Options,
    entries: [max_displayed_keys]DisplayedKey = undefined,
    entry_count: usize = 0,
    held_modifiers: [max_modifier_codes]u16 = undefined,
    held_modifier_count: usize = 0,
    revision: u64 = 0,

    pub fn init(options: Options) Tracker {
        options.validate();
        var tracker: Tracker = .{ .options = options };
        tracker.clear();
        tracker.revision = 0;
        return tracker;
    }

    pub fn clear(self: *Tracker) void {
        self.entry_count = 0;
        self.held_modifier_count = 0;
        self.revision += 1;
    }

    pub fn displayed(self: *const Tracker) []const DisplayedKey {
        return self.entries[0..self.entry_count];
    }

    pub fn comboKeys(self: *const Tracker, index: usize) []const u16 {
        std.debug.assert(index < self.entry_count);
        return self.entries[index].keys[0..self.entries[index].keys_len];
    }

    pub fn heldModifiers(self: *const Tracker) []const u16 {
        return self.held_modifiers[0..self.held_modifier_count];
    }

    pub fn updateOptions(self: *Tracker, options: Options) void {
        options.validate();
        const behavior_changed = self.options.separate_duplicate_keys != options.separate_duplicate_keys or
            self.options.combine_modifier_keys != options.combine_modifier_keys or
            self.options.unify_words != options.unify_words or
            self.options.backspace_edits_word != options.backspace_edits_word;
        self.options = options;
        if (behavior_changed) self.clear();
    }

    pub fn wordText(self: *const Tracker, index: usize) ?[]const u8 {
        std.debug.assert(index < self.entry_count);
        const entry = &self.entries[index];
        if (entry.word_len == 0) return null;
        return entry.word[0..entry.word_len];
    }

    fn hasCommandModifier(self: *const Tracker) bool {
        for (self.held_modifiers[0..self.held_modifier_count]) |code| {
            if (code == keymap.key_leftctrl or code == keymap.key_rightctrl or
                code == keymap.key_leftalt or code == keymap.key_rightalt or
                code == keymap.key_leftmeta or code == keymap.key_rightmeta) return true;
        }
        return false;
    }

    fn closeWord(self: *Tracker, now_ns: u128) void {
        if (self.entry_count == 0) return;
        const last = &self.entries[self.entry_count - 1];
        if (last.word_len == 0) return;
        last.extendable = false;
        last.last_active_ns = now_ns;
        self.revision += 1;
    }

    fn pushWord(self: *Tracker, codepoint: u21, now_ns: u128) void {
        while (self.entry_count >= self.options.max_keys) self.removeAt(0);
        const entry = &self.entries[self.entry_count];
        entry.* = .{};
        const width = std.unicode.utf8Encode(codepoint, entry.word[0..4]) catch return;
        entry.word_len = width;
        entry.word_count = 1;
        entry.word_last = codepoint;
        entry.last_active_ns = now_ns;
        entry.is_held = false;
        self.entry_count += 1;
        self.revision += 1;
    }

    fn appendWord(self: *Tracker, codepoint: u21, now_ns: u128) bool {
        if (self.entry_count == 0) {
            self.pushWord(codepoint, now_ns);
            return true;
        }
        const last = &self.entries[self.entry_count - 1];
        if (last.word_len == 0 or !last.extendable) {
            self.pushWord(codepoint, now_ns);
            return true;
        }
        if (!canExtendWord(last.word_last, codepoint)) return false;
        if (last.word_count >= self.options.max_word_length) {
            self.closeWord(now_ns);
            self.pushWord(codepoint, now_ns);
            return true;
        }
        var encoded: [4]u8 = undefined;
        const width = std.unicode.utf8Encode(codepoint, &encoded) catch return false;
        if (last.word_len + width > last.word.len) {
            self.closeWord(now_ns);
            self.pushWord(codepoint, now_ns);
            return true;
        }
        @memcpy(last.word[last.word_len..][0..width], encoded[0..width]);
        last.word_len += width;
        last.word_count += 1;
        last.word_last = codepoint;
        last.last_active_ns = now_ns;
        self.revision += 1;
        return true;
    }

    fn tryUnify(self: *Tracker, event: AddEvent) bool {
        if (self.hasCommandModifier()) return false;
        if (event.code == keymap.key_backspace) {
            if (self.options.backspace_edits_word) return self.unifyBackspace(event.now_ns);
            self.closeWord(event.now_ns);
            return false;
        }
        if (isWordBreak(event.code)) {
            self.closeWord(event.now_ns);
            return isWordSeparator(event.code);
        }
        const codepoint = event.char orelse return false;
        if (codepoint == ' ' or codepoint == '\t' or codepoint == '\n' or codepoint == '\r') {
            self.closeWord(event.now_ns);
            return true;
        }
        if (codepoint < 0x20 or (codepoint >= 0x7f and codepoint <= 0x9f)) return false;
        if (!self.appendWord(codepoint, event.now_ns)) {
            self.closeWord(event.now_ns);
            return false;
        }
        return true;
    }

    fn unifyBackspace(self: *Tracker, now_ns: u128) bool {
        if (self.entry_count == 0) return false;
        const index = self.entry_count - 1;
        const last = &self.entries[index];
        if (last.word_len == 0) return false;
        const codepoint = last.word_last orelse return false;
        const width = std.unicode.utf8CodepointSequenceLength(codepoint) catch 1;
        if (width > last.word_len) return false;
        last.word_len -= width;
        last.word_count -= 1;
        last.last_active_ns = now_ns;
        if (last.word_count == 0) {
            self.removeAt(index);
        } else {
            last.word_last = wordLastCodepoint(last.word[0..last.word_len]);
        }
        self.revision += 1;
        return true;
    }

    pub fn addKey(self: *Tracker, event: AddEvent) void {
        if (isModifier(event.code)) {
            self.holdModifier(event.code);
            return;
        }

        if (event.is_repeat) {
            if (self.options.unify_words and isWordSeparator(event.code)) {
                self.closeWord(event.now_ns);
                return;
            }
            self.refreshRepeat(event);
            return;
        }

        self.removeExpired(event.now_ns);
        if (self.options.unify_words and self.tryUnify(event)) return;
        var combo_buffer: [max_modifier_codes + 1]u16 = undefined;
        const combo = self.currentCombo(event.code, &combo_buffer);

        switch (self.mergeAction(combo)) {
            .increment => {
                std.debug.assert(self.entry_count > 0);
                const count = self.entries[self.entry_count - 1].count + 1;
                const keys = self.comboKeys(self.entry_count - 1);
                self.replaceLast(keys, count, event.now_ns);
            },
            .extend => {
                std.debug.assert(self.entry_count > 0);
                var keys: [max_combo_codes]u16 = undefined;
                const last_keys = self.comboKeys(self.entry_count - 1);
                std.debug.assert(last_keys.len < keys.len);
                @memcpy(keys[0..last_keys.len], last_keys);
                keys[last_keys.len] = event.code;
                const count = self.entries[self.entry_count - 1].count;
                self.replaceLast(keys[0 .. last_keys.len + 1], count, event.now_ns);
            },
            .new => self.push(combo, 1, event.now_ns),
        }
    }

    pub fn releaseKey(self: *Tracker, event: RemoveEvent) void {
        if (isModifier(event.code)) {
            var index: usize = 0;
            while (index < self.held_modifier_count) : (index += 1) {
                if (self.held_modifiers[index] == event.code) {
                    self.removeModifierAt(index);
                    break;
                }
            }
        }

        for (self.entries[0..self.entry_count]) |*entry| {
            const keys = entry.keys[0..entry.keys_len];
            if (!containsCode(keys, event.code)) continue;
            entry.is_held = false;
            entry.last_active_ns = event.now_ns;
            if (isModifier(event.code)) entry.extendable = false;
        }
        self.revision += 1;
    }

    pub fn removeExpired(self: *Tracker, now_ns: u128) void {
        var index = self.entry_count;
        while (index > 0) {
            index -= 1;
            const entry = self.entries[index];
            const elapsed = now_ns -| entry.last_active_ns;
            if (!entry.is_held and elapsed > self.options.display_timeout_ns) {
                self.removeAt(index);
            }
        }
    }

    fn holdModifier(self: *Tracker, code: u16) void {
        if (containsCode(self.heldModifiers(), code)) return;
        std.debug.assert(self.held_modifier_count < max_modifier_codes);
        self.held_modifiers[self.held_modifier_count] = code;
        self.held_modifier_count += 1;
    }

    fn removeModifierAt(self: *Tracker, index: usize) void {
        std.debug.assert(index < self.held_modifier_count);
        var cursor = index;
        while (cursor + 1 < self.held_modifier_count) : (cursor += 1) {
            self.held_modifiers[cursor] = self.held_modifiers[cursor + 1];
        }
        self.held_modifier_count -= 1;
    }

    fn currentCombo(self: *const Tracker, code: u16, buffer: []u16) []const u16 {
        const modifier_count = self.held_modifier_count;
        std.debug.assert(buffer.len >= modifier_count + 1);
        @memcpy(buffer[0..modifier_count], self.held_modifiers[0..modifier_count]);

        var index: usize = 1;
        while (index < modifier_count) : (index += 1) {
            const candidate = buffer[index];
            const rank = modifierRank(candidate);
            var cursor = index;
            while (cursor > 0) {
                if (modifierRank(buffer[cursor - 1]) <= rank) break;
                buffer[cursor] = buffer[cursor - 1];
                cursor -= 1;
            }
            buffer[cursor] = candidate;
        }

        buffer[modifier_count] = code;
        return buffer[0 .. modifier_count + 1];
    }

    fn mergeAction(self: *const Tracker, combo: []const u16) MergeAction {
        if (self.entry_count == 0) return .new;
        const last = self.entries[self.entry_count - 1];
        return decideMerge(.{
            .last_keys = last.keys[0..last.keys_len],
            .last_extendable = last.extendable,
            .current_combo = combo,
            .held_modifiers = self.held_modifiers[0..self.held_modifier_count],
            .separate_duplicate_keys = self.options.separate_duplicate_keys,
            .combine_modifier_keys = self.options.combine_modifier_keys,
            .max_combo_keys = self.options.max_combo_keys,
        });
    }

    fn refreshRepeat(self: *Tracker, event: AddEvent) void {
        if (self.entry_count == 0) return;
        const entry = &self.entries[self.entry_count - 1];
        if (entry.keys_len == 0) return;
        if (entry.keys[entry.keys_len - 1] != event.code) return;
        entry.last_active_ns = event.now_ns;
        entry.is_held = true;
        self.revision += 1;
    }

    fn replaceLast(self: *Tracker, keys: []const u16, count: usize, now_ns: u128) void {
        std.debug.assert(self.entry_count > 0);
        std.debug.assert(keys.len <= max_combo_codes);
        const extendable = self.entries[self.entry_count - 1].extendable;
        const entry = &self.entries[self.entry_count - 1];
        var copied_keys: [max_combo_codes]u16 = undefined;
        @memcpy(copied_keys[0..keys.len], keys);
        entry.* = .{};
        @memcpy(entry.keys[0..keys.len], copied_keys[0..keys.len]);
        entry.keys_len = keys.len;
        entry.count = count;
        entry.last_active_ns = now_ns;
        entry.is_held = true;
        entry.extendable = extendable;
        self.revision += 1;
    }

    fn push(self: *Tracker, keys: []const u16, count: usize, now_ns: u128) void {
        std.debug.assert(keys.len <= max_combo_codes);
        while (self.entry_count >= self.options.max_keys) self.removeAt(0);
        const entry = &self.entries[self.entry_count];
        entry.* = .{};
        @memcpy(entry.keys[0..keys.len], keys);
        entry.keys_len = keys.len;
        entry.count = count;
        entry.last_active_ns = now_ns;
        self.entry_count += 1;
        self.revision += 1;
    }

    fn removeAt(self: *Tracker, index: usize) void {
        std.debug.assert(index < self.entry_count);
        var cursor = index;
        while (cursor + 1 < self.entry_count) : (cursor += 1) {
            self.entries[cursor] = self.entries[cursor + 1];
        }
        self.entry_count -= 1;
        self.revision += 1;
    }
};

const ctrl = keymap.key_leftctrl;
const shift = keymap.key_leftshift;
const key_a = keymap.key_a;
const key_b = keymap.key_b;
const key_c = keymap.key_c;
const key_d = keymap.key_d;
const key_e = keymap.key_e;
const key_f = keymap.key_f;
const max = 4;

test "duplicate keys are separate by default" {
    const last = [_]u16{key_f};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &last,
        .held_modifiers = &.{},
        .separate_duplicate_keys = true,
        .combine_modifier_keys = false,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, action);
}

test "duplicate keys are grouped when disabled" {
    const last = [_]u16{key_f};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &last,
        .held_modifiers = &.{},
        .separate_duplicate_keys = false,
        .combine_modifier_keys = false,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.increment, action);
}

test "held modifier extends trailing bubble" {
    const last = [_]u16{ ctrl, key_a };
    const combo = [_]u16{ ctrl, key_b };
    const modifiers = [_]u16{ctrl};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &combo,
        .held_modifiers = &modifiers,
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.extend, action);
}

test "held modifier combines repeated keys" {
    const last = [_]u16{ ctrl, key_a };
    const modifiers = [_]u16{ctrl};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &last,
        .held_modifiers = &modifiers,
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.extend, action);
}

test "repeated keys without modifier stay separate" {
    const last = [_]u16{key_f};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &last,
        .held_modifiers = &.{},
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, action);
}

test "held modifier stops extending at the cap" {
    const last = [_]u16{ ctrl, key_a, key_b, key_c, key_d };
    const combo = [_]u16{ ctrl, key_e };
    const modifiers = [_]u16{ctrl};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &combo,
        .held_modifiers = &modifiers,
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, action);
}

test "released modifier starts a new bubble" {
    const last = [_]u16{ ctrl, key_a };
    const plain = [_]u16{key_b};
    const plain_action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &plain,
        .held_modifiers = &.{},
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, plain_action);

    const combo = [_]u16{ ctrl, key_b };
    const modifiers = [_]u16{ctrl};
    const unextendable_action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = false,
        .current_combo = &combo,
        .held_modifiers = &modifiers,
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, unextendable_action);
}

test "modifier combine is off by default" {
    const last = [_]u16{ ctrl, key_a };
    const combo = [_]u16{ ctrl, key_b };
    const modifiers = [_]u16{ctrl};
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &combo,
        .held_modifiers = &modifiers,
        .separate_duplicate_keys = true,
        .combine_modifier_keys = false,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, action);
}

test "adding a modifier starts a new bubble" {
    const last = [_]u16{ ctrl, key_a };
    const combo = [_]u16{ ctrl, shift, key_b };
    const modifiers = [_]u16{ ctrl, shift };
    const action = decideMerge(.{
        .last_keys = &last,
        .last_extendable = true,
        .current_combo = &combo,
        .held_modifiers = &modifiers,
        .separate_duplicate_keys = true,
        .combine_modifier_keys = true,
        .max_combo_keys = max,
    });
    try std.testing.expectEqual(MergeAction.new, action);
}

test "tracker orders modifiers before the pressed key" {
    var tracker = Tracker.init(.{ .combine_modifier_keys = true });
    tracker.addKey(.{ .code = keymap.key_leftmeta, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = shift, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = ctrl, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1 });

    const expected = [_]u16{ ctrl, shift, keymap.key_leftmeta, key_a };
    try std.testing.expectEqualSlices(u16, &expected, tracker.comboKeys(0));
}

test "tracker extends combos and stops combining after release" {
    var tracker = Tracker.init(.{ .combine_modifier_keys = true });
    tracker.addKey(.{ .code = ctrl, .is_repeat = false, .now_ns = 10 });
    try std.testing.expectEqual(@as(usize, 0), tracker.displayed().len);

    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 10 });
    tracker.addKey(.{ .code = key_b, .is_repeat = false, .now_ns = 11 });
    try std.testing.expectEqual(@as(usize, 1), tracker.displayed().len);
    const extended = [_]u16{ ctrl, key_a, key_b };
    try std.testing.expectEqualSlices(u16, &extended, tracker.comboKeys(0));

    tracker.releaseKey(.{ .code = ctrl, .now_ns = 12 });
    try std.testing.expect(!tracker.displayed()[0].is_held);
    try std.testing.expect(!tracker.displayed()[0].extendable);

    tracker.addKey(.{ .code = key_c, .is_repeat = false, .now_ns = 12 });
    try std.testing.expectEqual(@as(usize, 2), tracker.displayed().len);
    const plain = [_]u16{key_c};
    try std.testing.expectEqualSlices(u16, &plain, tracker.comboKeys(1));
}

test "repeat refreshes the trailing held key" {
    var tracker = Tracker.init(.{ .display_timeout_ns = 100 });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 10 });
    tracker.releaseKey(.{ .code = key_a, .now_ns = 20 });
    tracker.addKey(.{ .code = key_a, .is_repeat = true, .now_ns = 100 });
    try std.testing.expect(tracker.displayed()[0].is_held);
    try std.testing.expectEqual(@as(u128, 100), tracker.displayed()[0].last_active_ns);

    tracker.addKey(.{ .code = key_a, .is_repeat = true, .now_ns = 210 });
    try std.testing.expectEqual(@as(u128, 210), tracker.displayed()[0].last_active_ns);
    try std.testing.expectEqual(@as(usize, 1), tracker.displayed().len);
}

test "expiry removes only released entries past the timeout" {
    var tracker = Tracker.init(.{ .display_timeout_ns = 100 });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 10 });
    tracker.addKey(.{ .code = key_b, .is_repeat = false, .now_ns = 10 });

    tracker.releaseKey(.{ .code = key_a, .now_ns = 20 });
    tracker.releaseKey(.{ .code = key_b, .now_ns = 20 });
    tracker.removeExpired(120);
    try std.testing.expectEqual(@as(usize, 2), tracker.displayed().len);

    tracker.removeExpired(121);
    try std.testing.expectEqual(@as(usize, 0), tracker.displayed().len);
}

test "duplicate grouping increments the count" {
    var tracker = Tracker.init(.{ .separate_duplicate_keys = false });
    tracker.addKey(.{ .code = key_f, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = key_f, .is_repeat = false, .now_ns = 2 });
    try std.testing.expectEqual(@as(usize, 1), tracker.displayed().len);
    try std.testing.expectEqual(@as(usize, 2), tracker.displayed()[0].count);
}

test "adding a key evicts the oldest entry at the cap" {
    var tracker = Tracker.init(.{ .max_keys = 2 });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = key_b, .is_repeat = false, .now_ns = 2 });
    tracker.addKey(.{ .code = key_c, .is_repeat = false, .now_ns = 3 });
    try std.testing.expectEqual(@as(usize, 2), tracker.displayed().len);
    try std.testing.expectEqualSlices(u16, &[_]u16{key_b}, tracker.comboKeys(0));
    try std.testing.expectEqualSlices(u16, &[_]u16{key_c}, tracker.comboKeys(1));
}

test "clear resets held modifiers and displayed entries" {
    var tracker = Tracker.init(.{ .combine_modifier_keys = true });
    tracker.addKey(.{ .code = ctrl, .is_repeat = false, .now_ns = 1 });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1 });
    tracker.clear();
    try std.testing.expectEqual(@as(usize, 0), tracker.displayed().len);
    try std.testing.expectEqual(@as(usize, 0), tracker.heldModifiers().len);
}

test "unify words groups typed characters until a separator" {
    var tracker = Tracker.init(.{ .unify_words = true });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1, .char = 'a' });
    tracker.addKey(.{ .code = key_b, .is_repeat = false, .now_ns = 2, .char = 'b' });
    try std.testing.expectEqualStrings("ab", tracker.wordText(0).?);

    tracker.addKey(.{ .code = keymap.key_space, .is_repeat = false, .now_ns = 3 });
    try std.testing.expectEqualStrings("ab", tracker.wordText(0).?);
    try std.testing.expect(!tracker.displayed()[0].extendable);

    tracker.addKey(.{ .code = key_c, .is_repeat = false, .now_ns = 4, .char = 'c' });
    try std.testing.expectEqual(@as(usize, 2), tracker.entry_count);
    try std.testing.expectEqualStrings("c", tracker.wordText(1).?);
}

test "word text stays stable after stack reuse" {
    var tracker = Tracker.init(.{ .unify_words = true });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1, .char = 'a' });
    tracker.addKey(.{ .code = key_b, .is_repeat = false, .now_ns = 2, .char = 'b' });
    const word = tracker.wordText(0).?;

    var noise: [512]u8 = undefined;
    @memset(&noise, 0xaa);
    std.mem.doNotOptimizeAway(&noise);

    try std.testing.expectEqualStrings("ab", word);
}

test "unify words keeps punctuation as key pills" {
    var tracker = Tracker.init(.{ .unify_words = true });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1, .char = 'a' });
    tracker.addKey(.{ .code = keymap.key_dot, .is_repeat = false, .now_ns = 2, .char = '.' });
    try std.testing.expectEqual(@as(usize, 2), tracker.entry_count);
    try std.testing.expectEqualStrings("a", tracker.wordText(0).?);
    try std.testing.expectEqualSlices(u16, &[_]u16{keymap.key_dot}, tracker.comboKeys(1));
}

test "unify words keeps control keys as key pills" {
    var tracker = Tracker.init(.{ .unify_words = true, .separate_duplicate_keys = true });
    for (1..5) |index| {
        tracker.addKey(.{ .code = keymap.key_esc, .is_repeat = false, .now_ns = index * 2, .char = 0x1b });
        tracker.releaseKey(.{ .code = keymap.key_esc, .now_ns = index * 2 + 1 });
    }
    try std.testing.expectEqual(@as(usize, 4), tracker.displayed().len);
    for (tracker.displayed(), 0..) |_, index| {
        try std.testing.expect(tracker.wordText(index) == null);
        try std.testing.expectEqualSlices(u16, &[_]u16{keymap.key_esc}, tracker.comboKeys(index));
    }
}

test "unify words backspace edits the current word when enabled" {
    var tracker = Tracker.init(.{ .unify_words = true, .backspace_edits_word = true });
    tracker.addKey(.{ .code = key_a, .is_repeat = false, .now_ns = 1, .char = 'a' });
    tracker.addKey(.{ .code = key_b, .is_repeat = false, .now_ns = 2, .char = 'b' });
    tracker.addKey(.{ .code = keymap.key_backspace, .is_repeat = false, .now_ns = 3 });
    try std.testing.expectEqualStrings("a", tracker.wordText(0).?);
    tracker.addKey(.{ .code = keymap.key_backspace, .is_repeat = false, .now_ns = 4 });
    try std.testing.expectEqual(@as(usize, 0), tracker.entry_count);
}
