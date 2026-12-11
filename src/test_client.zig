//! Tiny subprocess client for the lsp-kit-backed smoke server.
const error_set = error{
    UnexpectedResponse,
    MissingResult,
    MissingServerInfo,
    ChildProcessFailed,
    MissingWorkDoneProgress,
    MissingSemanticTokensRefresh,
    MissingBuildFileWatcherRegistration,
};
const Error = error_set ||
    FixtureError ||
    SpawnError ||
    Args.Iterator.InitError ||
    Child.WaitError ||
    Transport.ReadError ||
    Transport.WriteError ||
    JsonParseError ||
    std.Io.Dir.RealPathFileAllocError ||
    OOM ||
    error{
        NeedleNotFound,
        Overflow,
        TestExpectedEqual,
        TestUnexpectedResult,
    };

var saw_work_done_progress_create = false;
var saw_progress_begin = false;
var saw_progress_end = false;
var saw_semantic_tokens_refresh = false;
var saw_inlay_hints_refresh = false;
var saw_build_file_watcher_registration = false;

/// Runs the end-to-end stdio smoke client against the built server binary.
pub fn main(init: Init) Error!void {
    const allocator = init.gpa;
    var args = try Args.Iterator.initAllocator(init.minimal.args, allocator);
    defer args.deinit();

    _ = args.skip();
    const server_path = args.next() orelse "zig-out/bin/zitron-ls";
    const fixture_text = try zitron.loadSmokeFixtureAlloc(init.io, allocator);
    defer allocator.free(fixture_text);
    const fixture_uri = try fixtureUriAlloc(init.io, allocator);
    defer allocator.free(fixture_uri);

    var child = try std.process.spawn(init.io, .{
        .argv = &.{server_path},
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .inherit,
    });
    errdefer child.kill(init.io);

    var read_buffer: [4096]u8 = undefined;
    var transport = Transport.Stdio.init(
        &read_buffer,
        child.stdout.?,
        child.stdin.?,
    );

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 1 },
        "initialize",
        ParamsType("initialize"),
        .{
            .processId = null,
            .clientInfo = .{ .name = "zitron-ls-test-client" },
            .capabilities = .{
                .general = .{
                    .positionEncodings = &.{ .@"utf-8", .@"utf-16" },
                },
                .workspace = .{
                    .didChangeWatchedFiles = .{ .dynamicRegistration = true },
                    .semanticTokens = .{ .refreshSupport = true },
                    .inlayHint = .{ .refreshSupport = true },
                },
                .window = .{
                    .workDoneProgress = true,
                },
            },
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectInitializeResponse(init.io, allocator, &transport.transport);

    try transport.transport.writeNotification(
        init.io,
        allocator,
        "initialized",
        ParamsType("initialized"),
        .{},
        .{ .emit_null_optional_fields = false },
    );

    try transport.transport.writeNotification(
        init.io,
        allocator,
        "textDocument/didOpen",
        ParamsType("textDocument/didOpen"),
        .{
            .textDocument = .{
                .uri = fixture_uri,
                .languageId = .{ .custom_value = "zitron" },
                .version = 1,
                .text = fixture_text,
            },
        },
        .{ .emit_null_optional_fields = false },
    );

    const overlap_insert_position = try positionAfterText(fixture_text, "%code {\n");
    const overlap_edits = [_][]const u8{
        "const smoke_overlap_00 = 0;\n",
        "const smoke_overlap_01 = smoke_overlap_00 + 1;\n",
        "const smoke_overlap_02 = smoke_overlap_01 + 1;\n",
        "const smoke_overlap_03 = smoke_overlap_02 + 1;\n",
        "const smoke_overlap_04 = smoke_overlap_03 + 1;\n",
        "const smoke_overlap_05 = smoke_overlap_04 + 1;\n",
        "const smoke_overlap_06 = smoke_overlap_05 + 1;\n",
        "const smoke_overlap_07 = smoke_overlap_06 + 1;\n",
        "const smoke_overlap_08 = smoke_overlap_07 + 1;\n",
        "const smoke_overlap_09 = smoke_overlap_08 + 1;\n",
        "const smoke_overlap_10 = smoke_overlap_09 + 1;\n",
        "const smoke_overlap_11 = smoke_overlap_10 + 1;\n",
        "const smoke_overlap_12 = smoke_overlap_11 + 1;\n",
        "const smoke_overlap_13 = smoke_overlap_12 + 1;\n",
        "const smoke_overlap_14 = smoke_overlap_13 + 1;\n",
        "const smoke_overlap_15 = smoke_overlap_14 + 1;\n",
    };
    for (overlap_edits, 2..) |edit_text, version| {
        try transport.transport.writeNotification(
            init.io,
            allocator,
            "textDocument/didChange",
            ParamsType("textDocument/didChange"),
            .{
                .textDocument = .{
                    .uri = fixture_uri,
                    .version = @intCast(version),
                },
                .contentChanges = &.{
                    .{ .text_document_content_change_partial = .{
                        .range = .{
                            .start = overlap_insert_position,
                            .end = overlap_insert_position,
                        },
                        .rangeLength = 0,
                        .text = edit_text,
                    } },
                },
            },
            .{ .emit_null_optional_fields = false },
        );
    }

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 3 },
        "textDocument/hover",
        ParamsType("textDocument/hover"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = try positionOfTextAfter(
                fixture_text,
                try byteIndexOf(fixture_text, "document ::= statement_list"),
                "statement_list",
            ),
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectHoverResponse(
        init.io,
        allocator,
        &transport.transport,
        3,
        "```zitron\n%type statement_list {?*PList}\n```",
    );

    const document_rule_index = try byteIndexOf(
        fixture_text,
        "document ::= statement_list",
    );

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 4 },
        "textDocument/definition",
        ParamsType("textDocument/definition"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = try positionOfTextAfter(
                fixture_text,
                document_rule_index + "document ::= ".len,
                "statement_list",
            ),
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectDefinitionResponse(init.io, allocator, &transport.transport, fixture_uri);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 5 },
        "textDocument/hover",
        ParamsType("textDocument/hover"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = try positionOfText(fixture_text, "Pik.init"),
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectAnyResponse(init.io, allocator, &transport.transport, 5);

    const build_uri = try buildUriAlloc(allocator, fixture_uri);
    defer allocator.free(build_uri);
    try transport.transport.writeNotification(
        init.io,
        allocator,
        "workspace/didChangeWatchedFiles",
        ParamsType("workspace/didChangeWatchedFiles"),
        .{ .changes = &.{.{
            .uri = build_uri,
            .type = .Changed,
        }} },
        .{ .emit_null_optional_fields = false },
    );

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 6 },
        "textDocument/references",
        ParamsType("textDocument/references"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = try positionOfTextAfter(
                fixture_text,
                document_rule_index + "document ::= ".len,
                "statement_list",
            ),
            .context = .{ .includeDeclaration = false },
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectReferencesResponse(init.io, allocator, &transport.transport, fixture_uri);

    const token_type_anchor = try byteIndexOf(fixture_text, "%token_type");
    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 7 },
        "textDocument/completion",
        ParamsType("textDocument/completion"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = lsp.offsets.indexToPosition(
                fixture_text,
                token_type_anchor + 2,
                offset_encoding,
            ),
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectCompletionResponse(init.io, allocator, &transport.transport);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 8 },
        "textDocument/documentSymbol",
        ParamsType("textDocument/documentSymbol"),
        .{
            .textDocument = .{ .uri = fixture_uri },
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectDocumentSymbolsResponse(init.io, allocator, &transport.transport);

    const pik_init_position = try positionOfText(fixture_text, "Pik.init");
    const pik_init_call_position = try positionAfterText(fixture_text, "Pik.init(");
    const pik_member_position = try positionAfterText(fixture_text, "Pik.");
    const full_range = Range{
        .start = Position{ .line = 0, .character = 0 },
        .end = lsp.offsets.indexToPosition(
            fixture_text,
            fixture_text.len,
            offset_encoding,
        ),
    };

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 9 },
        "textDocument/completion",
        ParamsType("textDocument/completion"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_member_position,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 9);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 10 },
        "textDocument/signatureHelp",
        ParamsType("textDocument/signatureHelp"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_init_call_position,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 10);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 11 },
        "textDocument/declaration",
        ParamsType("textDocument/declaration"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_init_position,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 11);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 12 },
        "textDocument/definition",
        ParamsType("textDocument/definition"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_init_position,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 12);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 13 },
        "textDocument/references",
        ParamsType("textDocument/references"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_init_position,
            .context = .{ .includeDeclaration = false },
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 13);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 14 },
        "textDocument/documentHighlight",
        ParamsType("textDocument/documentHighlight"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_init_position,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 14);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 15 },
        "textDocument/inlayHint",
        ParamsType("textDocument/inlayHint"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .range = full_range,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 15);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 16 },
        "textDocument/semanticTokens/full",
        ParamsType("textDocument/semanticTokens/full"),
        .{
            .textDocument = .{ .uri = fixture_uri },
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 16);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 17 },
        "textDocument/semanticTokens/range",
        ParamsType("textDocument/semanticTokens/range"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .range = full_range,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 17);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 18 },
        "textDocument/semanticTokens/full/delta",
        ParamsType("textDocument/semanticTokens/full/delta"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .previousResultId = "smoke-missing-previous-result",
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 18);

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 19 },
        "textDocument/rename",
        ParamsType("textDocument/rename"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_init_position,
            .newName = "smokeRenamed",
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectSuccessfulResponse(init.io, allocator, &transport.transport, 19);

    const slash_grammar_position = try positionOfText(fixture_text, "STAR SLASH PERCENT");
    const slash_terminal_position = Position{
        .line = slash_grammar_position.line,
        .character = slash_grammar_position.character + @as(u32, "STAR ".len),
    };
    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 20 },
        "textDocument/references",
        ParamsType("textDocument/references"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = slash_terminal_position,
            .context = .{ .includeDeclaration = false },
        },
        .{ .emit_null_optional_fields = false },
    );
    const slash_code_index = try byteIndexOf(fixture_text, "TokenKind.SLASH");
    var slash_code_position = try positionOfTextAfter(
        fixture_text,
        slash_code_index,
        "SLASH",
    );
    slash_code_position.line += overlap_edits.len;
    try expectTerminalReferencesResponse(
        init.io,
        allocator,
        &transport.transport,
        20,
        fixture_uri,
        slash_code_position,
    );

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 21 },
        "textDocument/references",
        ParamsType("textDocument/references"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = slash_code_position,
            .context = .{ .includeDeclaration = false },
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectTerminalReferencesResponse(
        init.io,
        allocator,
        &transport.transport,
        21,
        fixture_uri,
        slash_terminal_position,
    );

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 22 },
        "textDocument/typeDefinition",
        ParamsType("textDocument/typeDefinition"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = try positionOfTextAfter(
                fixture_text,
                document_rule_index + "document ::= ".len,
                "statement_list",
            ),
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectTypeDefinitionResponse(
        init.io,
        allocator,
        &transport.transport,
        22,
        fixture_uri,
        (try positionOfText(fixture_text, "%type statement_list")).line,
    );

    const pik_parameter_position = try positionOfTextAfter(
        fixture_text,
        try byteIndexOf(fixture_text, "fn pik_error_context(p: *Pik"),
        "p: *Pik",
    );
    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 23 },
        "textDocument/typeDefinition",
        ParamsType("textDocument/typeDefinition"),
        .{
            .textDocument = .{ .uri = fixture_uri },
            .position = pik_parameter_position,
        },
        .{ .emit_null_optional_fields = false },
    );
    try expectTypeDefinitionResponse(
        init.io,
        allocator,
        &transport.transport,
        23,
        fixture_uri,
        (try positionOfText(fixture_text, "pub const Pik = struct")).line,
    );

    if (!saw_work_done_progress_create or !saw_progress_begin or !saw_progress_end) {
        return error_set.MissingWorkDoneProgress;
    }
    if (!saw_semantic_tokens_refresh) {
        return error_set.MissingSemanticTokensRefresh;
    }
    if (!saw_build_file_watcher_registration) {
        return error_set.MissingBuildFileWatcherRegistration;
    }

    try formattingRoundTrip(
        init.io,
        allocator,
        &transport.transport,
        fixture_uri,
        fixture_text,
    );
    try typedHoverRoundTrip(init.io, allocator, &transport.transport, fixture_uri);

    try transport.transport.writeNotification(
        init.io,
        allocator,
        "textDocument/didClose",
        ParamsType("textDocument/didClose"),
        .{
            .textDocument = .{ .uri = fixture_uri },
        },
        .{ .emit_null_optional_fields = false },
    );

    try transport.transport.writeRequest(
        init.io,
        allocator,
        .{ .number = 2 },
        "shutdown",
        ParamsType("shutdown"),
        {},
        .{ .emit_null_optional_fields = false },
    );
    try expectShutdownResponse(init.io, allocator, &transport.transport);

    try transport.transport.writeNotification(
        init.io,
        allocator,
        "exit",
        ParamsType("exit"),
        {},
        .{ .emit_null_optional_fields = false },
    );
    child.stdin.?.close(init.io);
    child.stdin = null;

    const term = try child.wait(init.io);
    switch (term) {
        .exited => |code| if (code != 0) return error.ChildProcessFailed,
        else => return error.ChildProcessFailed,
    }
}

fn expectInitializeResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, 1);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const initialize_result = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = 1 })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const result =
        try std.json.parseFromValue(InitializeResult, allocator, initialize_result, .{
            .ignore_unknown_fields = true,
        });
    defer result.deinit();

    try expectEqual(
        PositionEncodingKind.@"utf-8",
        result.value.capabilities.positionEncoding.?,
    );
    try expectEqual(true, result.value.capabilities.documentFormattingProvider.?.bool);

    var stdout_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &stdout_buffer);
    stdout.interface.print("{s} {s}\n", .{
        (result.value.serverInfo orelse return error_set.MissingServerInfo).name,
        json_message,
    }) catch |err| switch (err) {
        error.WriteFailed => return stdout.err.?,
    };
    try stdout.flush();
}

fn expectHoverResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    id: i64,
    expected: []const u8,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, id);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const hover_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = id })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const hover = try std.json.parseFromValue(Hover, allocator, hover_value, .{
        .ignore_unknown_fields = true,
    });
    defer hover.deinit();

    switch (hover.value.contents) {
        .markup_content => |content| {
            try expectEqual(MarkupKind.markdown, content.kind);
            try expectEqualStrings(expected, content.value);
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn expectDefinitionResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    fixture_uri: []const u8,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, 4);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const definition_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = 4 })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const definition = try std.json.parseFromValue(
        ResultType("textDocument/definition"),
        allocator,
        definition_value,
        .{ .ignore_unknown_fields = true },
    );
    defer definition.deinit();

    const resolved = definition.value orelse return error_set.UnexpectedResponse;
    switch (resolved) {
        .definition => |target| switch (target) {
            .location => |location| {
                try expectEqualStrings(fixture_uri, location.uri);
                try expect(location.range.start.line > 0);
            },
            else => return error_set.UnexpectedResponse,
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn expectTypeDefinitionResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    id: i64,
    fixture_uri: []const u8,
    expected_line: u32,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, id);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const definition_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = id })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const definition = try std.json.parseFromValue(
        ResultType("textDocument/typeDefinition"),
        allocator,
        definition_value,
        .{ .ignore_unknown_fields = true },
    );
    defer definition.deinit();

    const resolved = definition.value orelse return error_set.UnexpectedResponse;
    switch (resolved) {
        .definition => |target| switch (target) {
            .location => |location| {
                try expectEqualStrings(fixture_uri, location.uri);
                try expectEqual(expected_line, location.range.start.line);
            },
            else => return error_set.UnexpectedResponse,
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn expectNullResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    id: i64,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, id);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    switch (parsed.value) {
        .response => |response| {
            if (response.id == null or !response.id.?.eql(.{ .number = id })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| {
                    if (maybe_result) |result| {
                        if (result != .null) return error_set.UnexpectedResponse;
                    }
                },
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn expectAnyResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    id: i64,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, id);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    switch (parsed.value) {
        .response => |response| {
            if (response.id == null or !response.id.?.eql(.{ .number = id })) {
                return error_set.UnexpectedResponse;
            }
            _ = response.result_or_error;
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn expectSuccessfulResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    id: i64,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, id);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    switch (parsed.value) {
        .response => |response| {
            if (response.id == null or !response.id.?.eql(.{ .number = id })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => {},
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn typedHoverRoundTrip(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    fixture_uri: []const u8,
) Error!void {
    const uri = try std.fmt.allocPrint(allocator, "{s}.hover.zy", .{fixture_uri});
    defer allocator.free(uri);
    const source =
        \\%token_type u8
        \\%default_type i64
        \\%type expr i32
        \\start ::= expr.
        \\expr(A) ::= NUMBER(N) fallback(F). @value(A; N, F)
        \\fallback(F) ::= . { F = 1; }
        \\%impl @value(A; N, F) { A = @intCast(N + F); }
    ;
    try transport.writeNotification(
        io,
        allocator,
        "textDocument/didOpen",
        ParamsType("textDocument/didOpen"),
        .{
            .textDocument = .{
                .uri = uri,
                .languageId = .{
                    .custom_value = "zitron",
                },
                .version = 1,
                .text = source,
            },
        },
        .{ .emit_null_optional_fields = false },
    );
    const cases = .{
        .{ "expr(A)", "A", "A: i32" },
        .{ "@value(A;", "@value", "@value(A: i32; N: u8, F: i64)" },
        .{ "%impl", "@value", "@value(A: i32; N: u8, F: i64)" },
        .{ "%impl", "N,", "N: u8" },
        .{ "{ A =", "A", "A: i32" },
        .{ "@intCast(N", "N", "N: u8" },
        .{ "N + F", "F", "F: i64" },
        .{ "{ F =", "F", "F: i64" },
    };
    inline for (cases, 26..) |case, id| {
        try transport.writeRequest(
            io,
            allocator,
            .{ .number = id },
            "textDocument/hover",
            ParamsType("textDocument/hover"),
            .{
                .textDocument = .{ .uri = uri },
                .position = try positionOfTextAfter(
                    source,
                    try byteIndexOf(source, case[0]),
                    case[1],
                ),
            },
            .{ .emit_null_optional_fields = false },
        );
        try expectHoverResponse(
            io,
            allocator,
            transport,
            id,
            "```zig\n" ++ case[2] ++ "\n```",
        );
    }
    try transport.writeNotification(
        io,
        allocator,
        "textDocument/didClose",
        ParamsType("textDocument/didClose"),
        .{
            .textDocument = .{ .uri = uri },
        },
        .{ .emit_null_optional_fields = false },
    );
}

fn formattingRoundTrip(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    uri: []const u8,
    source: []const u8,
) Error!void {
    var current = try allocator.dupe(u8, source);
    defer allocator.free(current);
    for (0..2) |pass| {
        try transport.writeNotification(
            io,
            allocator,
            "textDocument/didChange",
            ParamsType("textDocument/didChange"),
            .{
                .textDocument = .{ .uri = uri, .version = @intCast(100 + pass) },
                .contentChanges = &.{
                    .{
                        .text_document_content_change_whole_document = .{
                            .text = current,
                        },
                    },
                },
            },
            .{ .emit_null_optional_fields = false },
        );
        const id: i64 = @intCast(24 + pass);
        try transport.writeRequest(
            io,
            allocator,
            .{ .number = id },
            "textDocument/formatting",
            ParamsType(
                "textDocument/formatting",
            ),
            .{
                .textDocument = .{ .uri = uri },
                .options = .{ .tabSize = 4, .insertSpaces = true },
            },
            .{ .emit_null_optional_fields = false },
        );
        const message = try readResponseJsonMessage(io, allocator, transport, id);
        defer allocator.free(message);
        const parsed = try std.json.parseFromSlice(
            JsonRPCMessage,
            allocator,
            message,
            .{
                .ignore_unknown_fields = true,
            },
        );
        defer parsed.deinit();
        const value = switch (parsed.value) {
            .response => |response| switch (response.result_or_error) {
                .result => |result| result orelse return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            },
            else => return error_set.UnexpectedResponse,
        };
        const edits = try std.json.parseFromValue(
            []TextEdit,
            allocator,
            value,
            .{
                .ignore_unknown_fields = true,
            },
        );
        defer edits.deinit();
        if (pass == 0) {
            try expectEqual(@as(usize, 1), edits.value.len);
            try std.testing.expectEqualStrings(
                current,
                lsp.offsets.rangeToSlice(
                    current,
                    edits.value[0].range,
                    .@"utf-8",
                ),
            );
            const replacement = try allocator.dupe(u8, edits.value[0].newText);
            allocator.free(current);
            current = replacement;
        } else try expectEqual(@as(usize, 0), edits.value.len);
    }
}

fn expectReferencesResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    fixture_uri: []const u8,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, 6);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const references_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = 6 })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const references = try std.json.parseFromValue(
        ResultType("textDocument/references"),
        allocator,
        references_value,
        .{ .ignore_unknown_fields = true },
    );
    defer references.deinit();

    const resolved = references.value orelse return error_set.UnexpectedResponse;
    try expect(resolved.len > 0);
    for (resolved) |location| {
        try expectEqualStrings(fixture_uri, location.uri);
    }
}

fn expectTerminalReferencesResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    request_id: i64,
    fixture_uri: []const u8,
    expected_position: LspPosition,
) Error!void {
    const json_message = try readResponseJsonMessage(
        io,
        allocator,
        transport,
        request_id,
    );
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const references_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = request_id })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const references = try std.json.parseFromValue(
        ResultType("textDocument/references"),
        allocator,
        references_value,
        .{ .ignore_unknown_fields = true },
    );
    defer references.deinit();

    const resolved = references.value orelse return error_set.UnexpectedResponse;
    var found_expected_position = false;
    for (resolved) |location| {
        try expectEqualStrings(fixture_uri, location.uri);
        found_expected_position = found_expected_position or std.meta.eql(
            location.range.start,
            expected_position,
        );
    }
    try expect(found_expected_position);
}

fn expectCompletionResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, 7);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const completion_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = 7 })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const completion = try std.json.parseFromValue(
        ResultType("textDocument/completion"),
        allocator,
        completion_value,
        .{ .ignore_unknown_fields = true },
    );
    defer completion.deinit();

    const resolved = completion.value orelse return error_set.UnexpectedResponse;
    const items = switch (resolved) {
        .completion_items => |items| items,
        .completion_list => |list| list.items,
    };

    try expect(items.len >= 2);
    try expect(hasCompletionLabel(items, "%token_type"));
    try expect(hasCompletionLabel(items, "%type"));
    try expect(!hasCompletionLabel(items, "%ifdef"));
}

fn expectDocumentSymbolsResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, 8);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    const symbols_value = switch (parsed.value) {
        .response => |response| blk: {
            if (response.id == null or !response.id.?.eql(.{ .number = 8 })) {
                return error_set.UnexpectedResponse;
            }
            switch (response.result_or_error) {
                .result => |maybe_result| break :blk maybe_result orelse
                    return error_set.MissingResult,
                .@"error" => return error_set.UnexpectedResponse,
            }
        },
        else => return error_set.UnexpectedResponse,
    };

    const symbols_result = try std.json.parseFromValue(
        ResultType("textDocument/documentSymbol"),
        allocator,
        symbols_value,
        .{ .ignore_unknown_fields = true },
    );
    defer symbols_result.deinit();

    const resolved = symbols_result.value orelse return error_set.UnexpectedResponse;
    const symbols = switch (resolved) {
        .document_symbols => |items| items,
        .symbol_informations => return error_set.UnexpectedResponse,
    };

    try expect(hasDocumentSymbol(symbols, "document", .Class));
    try expect(hasDocumentSymbol(symbols, "statement_list", .Class));
}

fn expectShutdownResponse(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
) Error!void {
    const json_message = try readResponseJsonMessage(io, allocator, transport, 2);
    defer allocator.free(json_message);

    const parsed = try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
        .ignore_unknown_fields = true,
    });
    defer parsed.deinit();

    switch (parsed.value) {
        .response => |response| {
            if (response.id == null or !response.id.?.eql(.{ .number = 2 })) {
                return error_set.UnexpectedResponse;
            }
        },
        else => return error_set.UnexpectedResponse,
    }
}

fn readResponseJsonMessage(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    id: i64,
) Error![]u8 {
    while (true) {
        const json_message = try transport.readJsonMessage(io, allocator);
        errdefer allocator.free(json_message);

        const parsed =
            try std.json.parseFromSlice(JsonRPCMessage, allocator, json_message, .{
                .ignore_unknown_fields = true,
            });
        defer parsed.deinit();

        switch (parsed.value) {
            .response => |response| {
                if (response.id == null or !response.id.?.eql(.{ .number = id })) {
                    return error_set.UnexpectedResponse;
                }
                return json_message;
            },
            .notification => {
                try observeServerNotification(parsed.value.notification);
                allocator.free(json_message);
                continue;
            },
            .request => {
                try answerServerRequest(io, allocator, transport, parsed.value.request);
                allocator.free(json_message);
                continue;
            },
        }
    }
}

fn observeServerNotification(notification: JsonRPCMessage.Notification) Error!void {
    if (!std.mem.eql(u8, notification.method, "$/progress")) return;
    const params = notification.params orelse return error_set.UnexpectedResponse;
    const params_object = switch (params) {
        .object => |object| object,
        else => return error_set.UnexpectedResponse,
    };
    const value = params_object.get("value") orelse return error_set.UnexpectedResponse;
    const value_object = switch (value) {
        .object => |object| object,
        else => return error_set.UnexpectedResponse,
    };
    const kind = switch (value_object.get("kind") orelse
        return error_set.UnexpectedResponse) {
        .string => |kind| kind,
        else => return error_set.UnexpectedResponse,
    };
    if (std.mem.eql(u8, kind, "begin")) {
        saw_progress_begin = true;
    } else if (std.mem.eql(u8, kind, "end")) {
        saw_progress_end = true;
    }
}

fn answerServerRequest(
    io: std.Io,
    allocator: Allocator,
    transport: *Transport,
    request: JsonRPCMessage.Request,
) Error!void {
    if (std.mem.eql(u8, request.method, "window/workDoneProgress/create")) {
        saw_work_done_progress_create = true;
    } else if (std.mem.eql(u8, request.method, "workspace/semanticTokens/refresh")) {
        saw_semantic_tokens_refresh = true;
    } else if (std.mem.eql(u8, request.method, "workspace/inlayHint/refresh")) {
        saw_inlay_hints_refresh = true;
    } else if (std.mem.eql(u8, request.method, "client/registerCapability")) {
        try observeBuildFileWatcherRegistration(request.params);
    } else {
        return error_set.UnexpectedResponse;
    }

    try transport.writeResponse(
        io,
        allocator,
        request.id,
        ?void,
        null,
        .{ .emit_null_optional_fields = false },
    );
}

fn observeBuildFileWatcherRegistration(params: ?Value) Error!void {
    const params_object = switch (params orelse return error_set.UnexpectedResponse) {
        .object => |object| object,
        else => return error_set.UnexpectedResponse,
    };
    const registrations = switch (params_object.get("registrations") orelse
        return error_set.UnexpectedResponse) {
        .array => |array| array,
        else => return error_set.UnexpectedResponse,
    };
    if (registrations.items.len != 1) return error_set.UnexpectedResponse;
    const registration = switch (registrations.items[0]) {
        .object => |object| object,
        else => return error_set.UnexpectedResponse,
    };
    const method = switch (registration.get("method") orelse
        return error_set.UnexpectedResponse) {
        .string => |string| string,
        else => return error_set.UnexpectedResponse,
    };
    if (!std.mem.eql(
        u8,
        method,
        "workspace/didChangeWatchedFiles",
    )) return error_set.UnexpectedResponse;
    const options = switch (registration.get("registerOptions") orelse
        return error_set.UnexpectedResponse) {
        .object => |object| object,
        else => return error_set.UnexpectedResponse,
    };
    const watchers = switch (options.get("watchers") orelse
        return error_set.UnexpectedResponse) {
        .array => |array| array,
        else => return error_set.UnexpectedResponse,
    };
    if (watchers.items.len != 1) return error_set.UnexpectedResponse;
    const watcher = switch (watchers.items[0]) {
        .object => |object| object,
        else => return error_set.UnexpectedResponse,
    };
    const pattern = switch (watcher.get("globPattern") orelse
        return error_set.UnexpectedResponse) {
        .string => |string| string,
        else => return error_set.UnexpectedResponse,
    };
    const kind = switch (watcher.get("kind") orelse return error_set.UnexpectedResponse) {
        .integer => |integer| integer,
        else => return error_set.UnexpectedResponse,
    };
    if (!std.mem.eql(
        u8,
        pattern,
        "**/build.zig",
    ) or kind != 2) return error_set.UnexpectedResponse;
    saw_build_file_watcher_registration = true;
}

fn buildUriAlloc(allocator: Allocator, fixture_uri: []const u8) Error![]u8 {
    const marker = "/samples/";
    const index = std.mem.lastIndexOf(u8, fixture_uri, marker) orelse
        return error.NeedleNotFound;
    return try std.mem.concat(allocator, u8, &.{ fixture_uri[0..index], "/build.zig" });
}

fn byteIndexOf(haystack: []const u8, needle: []const u8) error{NeedleNotFound}!usize {
    return std.mem.indexOf(u8, haystack, needle) orelse error.NeedleNotFound;
}

fn byteIndexOfAfter(
    haystack: []const u8,
    start_index: usize,
    needle: []const u8,
) error{NeedleNotFound}!usize {
    const relative = std.mem.indexOf(
        u8,
        haystack[start_index..],
        needle,
    ) orelse return error.NeedleNotFound;
    return start_index + relative;
}

fn fixtureUriAlloc(
    io: std.Io,
    allocator: Allocator,
) (std.Io.Dir.RealPathFileAllocError || OOM)![]u8 {
    const absolute_path = try std.Io.Dir.cwd().realPathFileAlloc(
        io,
        zitron.smokeFixturePath(),
        allocator,
    );
    defer allocator.free(absolute_path);
    return std.mem.concat(allocator, u8, &.{ "file://", absolute_path });
}

fn positionOfText(
    haystack: []const u8,
    needle: []const u8,
) error{NeedleNotFound}!Position {
    const index = try byteIndexOf(haystack, needle);
    return lsp.offsets.indexToPosition(haystack, index, offset_encoding);
}

fn positionAfterText(
    haystack: []const u8,
    needle: []const u8,
) error{NeedleNotFound}!Position {
    const index = try byteIndexOf(haystack, needle);
    return lsp.offsets.indexToPosition(haystack, index + needle.len, offset_encoding);
}

fn positionOfTextAfter(
    haystack: []const u8,
    start_index: usize,
    needle: []const u8,
) error{NeedleNotFound}!Position {
    const index = try byteIndexOfAfter(haystack, start_index, needle);
    return lsp.offsets.indexToPosition(haystack, index, offset_encoding);
}

fn hasCompletionLabel(items: []const CompletionItem, label: []const u8) bool {
    for (items) |item| {
        if (std.mem.eql(u8, item.label, label)) return true;
    }
    return false;
}

fn hasDocumentSymbol(
    items: []const DocumentSymbol,
    name: []const u8,
    kind: SymbolKind,
) bool {
    for (items) |item| {
        if (std.mem.eql(u8, item.name, name) and item.kind == kind) return true;
        if (item.children) |children| {
            if (hasDocumentSymbol(children, name, kind)) return true;
        }
    }
    return false;
}

const std = @import("std");
const JsonParseError = ParseFromValueError || error{
    BufferUnderrun,
    SyntaxError,
    UnexpectedEndOfInput,
    ValueTooLong,
};
const OOM = std.mem.Allocator.Error;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const lsp = @import("lsp");
const zitron = @import("zitron-ls");
const offset_encoding: Encoding = .@"utf-8";

const FixtureError = zitron.FixtureError;
const SpawnError = std.process.SpawnError;
const Args = std.process.Args;
const Child = std.process.Child;
const Transport = lsp.Transport;
const ParseFromValueError = std.json.ParseFromValueError;
const Encoding = lsp.offsets.Encoding;
const Init = std.process.Init;
const ParamsType = lsp.ParamsType;
const Range = lsp.types.flat.Range;
const Position = lsp.types.flat.Position;
const Allocator = std.mem.Allocator;
const JsonRPCMessage = lsp.JsonRPCMessage;
const InitializeResult = lsp.types.flat.InitializeResult;
const PositionEncodingKind = lsp.types.flat.PositionEncodingKind;
const Hover = lsp.types.Hover;
const MarkupKind = lsp.types.MarkupKind;
const ResultType = lsp.ResultType;
const TextEdit = lsp.types.flat.TextEdit;
const LspPosition = lsp.types.Position;
const Value = std.json.Value;
const CompletionItem = lsp.types.flat.CompletionItem;
const DocumentSymbol = lsp.types.flat.DocumentSymbol;
const SymbolKind = lsp.types.flat.SymbolKind;
