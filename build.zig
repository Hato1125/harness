const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "harness",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the harness");
    run_step.dependOn(&run_cmd.step);

    const tests = b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tool.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&b.addRunArtifact(tests).step);

    const zlinter = b.lazyImport(@This(), "zlinter") orelse return;

    const lint_step = b.step("lint", "Run linter");
    lint_step.dependOn(step: {
        var linter = zlinter.builder(b, .{});
        linter.addPaths(.{
            .include_dirs = &.{b.path("src")},
            .include_files = &.{
                b.path("build.zig"),
                b.path("build.zig.zon"),
            },
        });
        inline for (std.enums.values(zlinter.BuiltinLintRule)) |rule| {
            if (rule == .declaration_naming) {
                linter.addRule(.{ .builtin = rule }, .{
                    .decl_name_min_len = .off,
                });
            } else if (rule == .field_naming) {
                linter.addRule(.{ .builtin = rule }, .{
                    .error_field_min_len = .off,
                    .enum_field_min_len = .off,
                    .struct_field_min_len = .off,
                    .union_field_min_len = .off,
                });
            } else if (rule == .require_braces) {
                linter.addRule(.{ .builtin = rule }, .{
                    .if_statement = .off,
                    .for_statement = .off,
                    .catch_statement = .off,
                });
            } else if (rule == .require_doc_comment) {
                linter.addRule(.{ .builtin = rule }, .{
                    .public_severity = .off,
                });
            } else {
                linter.addRule(.{ .builtin = rule }, .{});
            }
        }

        break :step linter.build();
    });
}
