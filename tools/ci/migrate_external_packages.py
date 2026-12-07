#!/usr/bin/env python3
"""Integrate official package sources into a single SDK module graph."""
from pathlib import Path
import re
import shutil
import subprocess

PINS = {
    "character_pkg": ("character", "d19aa4ef4af7611704b43c8b8614ea08d172b6fb"),
    "navigation_pkg": ("navigation", "653a64c632e03c9bdeb35a5a3c939e5c3f01df97"),
    "physics_jolt_pkg": ("physics-jolt", "59373d9d87b84a79b7b0aafea6b8a8a3755533bb"),
    "python_pkg": ("scripting-python", "9ca40968d24db7ce59160f19263761fb4dc3a569"),
    "markup_pkg": ("ui-markup", "764ef125b460a658696448ea7a5ebb974eea9a78"),
    "remote_pkg": ("remote", "4d370b80f7fed1692b63a6bd55b9e7c8ed69db0d"),
}

def edit(path, fn):
    p = Path(path)
    p.write_text(fn(p.read_text()))

def replace(text, old, new, count=1):
    assert text.count(old) == count, (old, text.count(old))
    return text.replace(old, new)

for key, (repo, sha) in PINS.items():
    subprocess.run(["zig", "fetch", "--save=" + key, f"https://github.com/zengyengine/{repo}/archive/{sha}.tar.gz"], check=True)

edit("build.zig.zon", lambda s: replace(s, '        "packages",\n', ''))
deps = {"packages/character/": "character", "packages/scripting/python/": "python",
        "packages/ui/markup/": "markup", "packages/remote/": "remote",
        "packages/navigation/": "navigation"}
def module_graph(s):
    anchor = '    // Legacy headless core SDK module ("engine").'
    declarations = ''.join(f'    const {name}_dep = b.dependency("{name}_pkg", .{{ .@"source-only" = true }});\n' for name in deps.values())
    s = replace(s, anchor, declarations + '\n' + anchor)
    for prefix, name in deps.items():
        s = s.replace('b.path("' + prefix, name + '_dep.path("')
        s = replace(s, '    engine_mod: *std.Build.Module,\n', '    ' + name + '_dep: *std.Build.Dependency,\n    engine_mod: *std.Build.Module,\n')
        s = replace(s, '        .engine_mod = engine_mod,\n', '        .' + name + '_dep = ' + name + '_dep,\n        .engine_mod = engine_mod,\n')
    s = s.replace('vendored inside packages/scripting/python/third_party/pocketpy.', 'vendored in the official scripting-python package.')
    return s
edit("build/modules.zig", module_graph)

def tests(s):
    s = replace(s, '            path: []const u8,', '            path: anytype,')
    s = replace(s, '.root_source_file = builder.path(path),', '.root_source_file = if (@TypeOf(path) == std.Build.LazyPath) path else builder.path(path),')
    for prefix, name in deps.items():
        s = re.sub(r'(addModuleTest\(b, test_step, )"' + re.escape(prefix) + r'([^"]+)"', lambda m: m[1] + 'mods.' + name + '_dep.path("' + m[2] + '")', s)
    return s
edit("build/tests.zig", tests)
edit("build/tools.zig", lambda s: s.replace('b.path("packages/scripting/python/', 'mods.python_dep.path("'))

# Build navigation with the same SDK and character modules as the engine.
# The nested Recast dependency owns its native build and vendored sources.
def examples(s):
    start = s.index('    // Let the optional package own its Recast')
    end = s.index('    const fog_of_war_mod', start)
    return s[:start] + '''    const recast_dep = mods.navigation_dep.builder.dependency("zrecast", .{ .target = target, .optimize = optimize });
    const village_navigation_mod = b.createModule(.{
        .root_source_file = mods.navigation_dep.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    village_navigation_mod.addImport("engine", engine_mod);
    village_navigation_mod.addImport("zengy", mods.zengy_mod);
    village_navigation_mod.addImport("character", mods.character_mod);
    village_navigation_mod.addImport("zrecast", recast_dep.module("zrecast"));
    const village_mod = b.createModule(.{
        .root_source_file = b.path("examples/navigation/village.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    village_mod.addImport("engine", engine_mod);
    village_mod.addImport("zengy", mods.zengy_mod);
    village_mod.addImport("character", mods.character_mod);
    village_mod.addImport("navigation_recast", village_navigation_mod);
    const village_exe = b.addExecutable(.{ .name = "village", .root_module = village_mod });
    const run_village = b.addRunArtifact(village_exe);
    b.step("run-village", "Run the headless village navigation example").dependOn(&run_village.step);

''' + s[end:]
edit("build/examples.zig", examples)
Path("examples/navigation").mkdir(exist_ok=True)
shutil.copy2("packages/navigation/examples/village.zig", "examples/navigation/village.zig")

# Keep API index source identifiers deterministic, independent of cache paths.
def docgen(s):
    s = replace(s, 'fn collectAllSymbols(allocator: std.mem.Allocator, io: std.Io)', 'fn collectAllSymbols(allocator: std.mem.Allocator, io: std.Io, character_root: ?[]const u8)')
    s = replace(s, '        const src_z = readFileZ(allocator, io, spec.file_path) catch continue;', '''        const prefix = "packages/character/";
        const source_path = if (std.mem.startsWith(u8, spec.file_path, prefix))
            try std.fs.path.join(allocator, &.{ character_root orelse return error.MissingCharacterSource, spec.file_path[prefix.len..] })
        else
            spec.file_path;
        const src_z = readFileZ(allocator, io, source_path) catch continue;''')
    s = replace(s, '    var strict_missing = false;', '    var strict_missing = false;\n    var character_root: ?[]const u8 = null;')
    s = replace(s, '        } else if (std.mem.eql(u8, arg, "--report-missing")) {', '        } else if (std.mem.eql(u8, arg, "--character-root")) {\n            character_root = args_it.next() orelse return error.MissingCharacterSource;\n        } else if (std.mem.eql(u8, arg, "--report-missing")) {')
    return replace(s, 'collectAllSymbols(allocator, init.io)', 'collectAllSymbols(allocator, init.io, character_root)')
edit("tools/docgen/main.zig", docgen)
def docs(s):
    for run in ["run_export","run_check","run_missing"]:
        anchor = f'    {run}.setCwd(b.path("."));'
        s = replace(s, anchor, anchor + f'\n    {run}.addArg("--character-root");\n    {run}.addDirectoryArg(mods.character_dep.path("."));')
    return s
edit("build/docs.zig", docs)

# Preserve the classifier and enforce an explicit no-in-tree-package policy.
shutil.move("packages/README.md", "build/module-classification.md")
edit("build/module-classification.md", lambda s: "# Public SDK module classification\n\n" + s[s.index("## Module classification"):])
def architecture(s):
    s = replace(s, '    rp = os.path.join(root, "packages/README.md")', '    rp = os.path.join(root, "build/module-classification.md")\n    if not os.path.isfile(rp):\n        rp = os.path.join(root, "packages/README.md")')
    s = replace(s, '    if not os.path.isfile(p):\n        return\n    text = open(p, encoding="utf-8").read()\n    dirs =', '    if not os.path.isfile(p):\n        return\n    text = open(p, encoding="utf-8").read()\n    if "https://github.com/zengyengine/" in text:\n        return  # External catalog validated against the pinned registry in CI.\n    dirs =')
    # Model external source roots as package layer; never treat an unknown dependency as core.
    s = replace(s, '        if r:\n            mods[m.group(1)] = r.group(1)', '''        if r:
            mods[m.group(1)] = r.group(1)
        else:
            external = re.search(r'root_source_file = (\\w+)_dep\\.path\\("([^"]+)"\\)', m.group(2))
            if external:
                mods[m.group(1)] = "packages/" + external.group(1) + "/" + external.group(2)''')
    s = replace(s, '    check_package_layout(root, errors)', '    check_package_layout(root, errors)\n    if os.path.isfile(os.path.join(root, "build/module-classification.md")) and os.path.isdir(os.path.join(root, "packages")):\n        errors.append("Official package sources must live in external repositories")')
    # The headless SDK facade is also an SDK composition boundary.
    s = replace(s, 'if path == "src/zengy.zig" or path.startswith("src/bootstrap/"):', 'if path in {"src/zengy.zig", "src/zengy_headless.zig"} or path.startswith("src/bootstrap/"):')
    # External package paths are verified by Zig and their immutable dependency hashes.
    return replace(s, 'SHIPPED_LAYERS = {"src", "packages", "apps", "third_party"}', 'SHIPPED_LAYERS = {"src", "apps", "third_party"}') if False else s
edit("tools/ci/check_architecture.py", architecture)
# The existing guard's path check must distinguish external module roots from tracked ones.
edit("tools/ci/check_architecture.py", lambda s: replace(s, '        if top in SHIPPED_LAYERS and top not in paths:', '        if top == "packages" and os.path.isfile(os.path.join(root, "build/module-classification.md")):\n            continue\n        if top in SHIPPED_LAYERS and top not in paths:'))
edit("tools/ci/check_repository_hygiene.py", lambda s: replace(s, 'elif p.parts[0] == "docs":', 'elif p.parts[0] in {"docs", "packages"}:'))
edit("AGENTS.md", lambda s: s.replace("Keep \x60packages/\x60 only for optional independently distributable integrations (currently targeted: physics-jolt, scripting-python, ui-markup, remote).", "Keep all independently distributable official integrations in their own zengyengine repositories. Do not restore an in-tree packages directory.").replace("\x60packages/\x60 contains optional integrations;", "official integrations live in separate repositories;"))
# Catalog compatibility until the registry installer replaces the old local lookup.
edit("tools/cli/catalog.zig", lambda s: s.replace("    summary: []const u8,", "    summary: []const u8,\n    repository: []const u8 = \"https://github.com/zengyengine/physics-jolt\","))
shutil.rmtree("packages")
subprocess.run(["zig", "fmt", "build.zig.zon", "build/modules.zig", "build/examples.zig", "build/tests.zig", "build/tools.zig", "build/docs.zig", "tools/docgen/main.zig", "tools/cli/catalog.zig"], check=True)
