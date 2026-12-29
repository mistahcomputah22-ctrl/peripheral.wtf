#!/usr/bin/env python3
# gen_loader.py — builds the consolidated peripheral.wtf init.lua
#
# Reads every module file verbatim and embeds its source as a Lua long-bracket
# string chunk, then assembles init.lua:
#   * ui/library.lua first (raw script; exports getgenv().library)
#   * then the remaining core/module files compiled with loadstring()
#   * ui/setup.lua last
# MainLoop()/Cleanup() and the final getgenv() export are carried over from the
# current init.lua untouched. No readfile() is used anywhere: the executor's
# readfile resolves from its own download cache rather than real disk, so newly
# added module files were missing with "Module file not found".
import os
import sys

BASE = r"C:\Users\mistah conputahsigma\Desktop\peripheral.wtf"
SRC_INIT = os.path.join(BASE, "init.lua")
OUT_INIT = os.path.join(BASE, "init.lua")

MODULES = [
    "ui/library.lua",
    "core/services.lua",
    "core/constants.lua",
    "core/state.lua",
    "core/network.lua",
    "core/reflection.lua",
    "modules/world/environment.lua",
    "modules/world/wallbang.lua",
    "modules/visuals/drawings.lua",
    "modules/visuals/appearance.lua",
    "modules/visuals/hitmarker.lua",
    "modules/misc.lua",
    "modules/perks.lua",
    "modules/movement/fly.lua",
    "modules/esp/visibility.lua",
    "modules/esp/world_esp.lua",
    "modules/esp/player_esp.lua",
    "modules/combat/prediction.lua",
    "modules/combat/silent_aim.lua",
    "modules/combat/weapon_mods.lua",
    "modules/combat/melee.lua",
    "modules/combat/no_recoil.lua",
    "modules/combat/aimbot.lua",
    "ui/setup.lua",
]


def read_source(rel):
    with open(os.path.join(BASE, rel), "r", encoding="utf-8-sig") as fh:
        return fh.read()


def split_bracket(content):
    """Return (opener, closer) so that `closer` does not occur inside content."""
    level = 1
    while ("]" + "=" * level + "]") in content:
        level += 1
    return "[" + "=" * level + "[", "]" + "=" * level + "]"


def embed(content):
    if content and not content.endswith("\n"):
        content = content + "\n"
    opener, closer = split_bracket(content)
    return opener, content, closer


with open(SRC_INIT, "r", encoding="utf-8") as fh:
    current = fh.read()

# --- Head: keep everything up to (not including) resolveBaseDir() -----------
anchor_head = "local function resolveBaseDir()"
idx_head = current.find(anchor_head)
if idx_head < 0:
    sys.exit("FATAL: anchor 'local function resolveBaseDir()' not found in current init.lua")
pre = current[:idx_head]

# --- Middle: inline table + loader ------------------------------------------
middle_lines = [
    "-- peripheral.wtf consolidated loader",
    "--",
    "-- Every module source is inlined below as a Lua string chunk and compiled",
    "-- with loadstring(). This removes the readfile() dependency entirely: the",
    "-- executor's readfile resolves from its own download cache rather than real",
    "-- disk, so newly added module files (e.g. modules/combat/melee.lua) were",
    "-- missing with \"Module file not found\". Embedding the sources avoids that.",
    "--",
    "-- Load order: ui/library.lua first (raw script; exports getgenv().library),",
    "-- then core/module files as loadstring() chunks, ui/setup.lua last.",
    "--",
    "",
    "local INLINE = {",
]
for rel in MODULES:
    opener, content, closer = embed(read_source(rel))
    middle_lines.append('    ["%s"] = %s' % (rel, opener))
    middle_lines.append(content)
    middle_lines.append(closer + ",")
middle_lines.append("}")
middle_lines.append("")
middle_lines.append("local function loadInline(name)")
middle_lines.append("    local source = INLINE[name]")
middle_lines.append("    if type(source) ~= \"string\" then")
middle_lines.append("        error(string.format(\"[peripheral.wtf] Missing inlined module: %s\", name))")
middle_lines.append("    end")
middle_lines.append("    local chunk, compileErr = loadstring(source, \"@\" .. name)")
middle_lines.append("    if not chunk then")
middle_lines.append("        error(string.format(\"[peripheral.wtf] Failed to compile %s: %s\", name, tostring(compileErr)))")
middle_lines.append("    end")
middle_lines.append("    return chunk()")
middle_lines.append("end")
middle_lines.append("")
middle_lines.append("-- ui/library.lua is a raw script (it exports getgenv().library); load it first.")
middle_lines.append("local libOk, libErr = pcall(loadInline, \"ui/library.lua\")")
middle_lines.append("if not libOk then")
middle_lines.append("    error(string.format(\"[peripheral.wtf] Failed to load ui/library.lua: %s\", tostring(libErr)))")
middle_lines.append("end")
middle_lines.append("")
middle_lines.append("local Library = getgenv().library or library")
middle_lines.append("if not Library then")
middle_lines.append('    error("[peripheral.wtf] ui/library.lua executed but did not set getgenv().library.")')
middle_lines.append("end")
middle_lines.append("")
middle_lines.append("local Ctx = {")
middle_lines.append("    Library = Library,")
middle_lines.append("    Options = Library.flags,")
middle_lines.append("}")
middle_lines.append("")
middle_lines.append("-- Remaining modules, loaded in dependency order (ui/library.lua already loaded).")
middle_lines.append("local MODULES = {")
for rel in MODULES[1:]:
    middle_lines.append('    "%s",' % rel)
middle_lines.append("}")
middle_lines.append("")
middle_lines.append("for _, path in ipairs(MODULES) do")
middle_lines.append("    local ok, runErr = pcall(function()")
middle_lines.append("        local modInit = loadInline(path)")
middle_lines.append("        if type(modInit) == \"function\" then")
middle_lines.append("            modInit(Ctx)")
middle_lines.append("        end")
middle_lines.append("    end)")
middle_lines.append("    if not ok then")
middle_lines.append('        error(string.format("[peripheral.wtf] Error initializing %s: %s", path, tostring(runErr)))')
middle_lines.append("    end")
middle_lines.append("end")
middle_lines.append("")

middle = "\n".join(middle_lines) + "\n"

# --- Tail: keep everything from the Services locals to EOF ------------------
anchor_tail = "local Services"
idx_tail = current.find(anchor_tail)
if idx_tail < 0:
    sys.exit("FATAL: anchor 'local Services' not found in current init.lua")
post = current[idx_tail:]

new_init = pre + middle + post

# --- Self-verification: every embedded source must round-trip verbatim ------
missing = []
for rel in MODULES:
    source = read_source(rel)
    if source not in new_init:
        missing.append(rel)
if missing:
    sys.exit("FATAL: sources not embedded verbatim: %s" % ", ".join(missing))

for probe in ["local function MainLoop()", "local function Cleanup()",
              "getgenv().CheatLoaded = true", "getgenv().PERIPHERAL_CTX = Ctx",
              "Ctx.UI.SetupUI()", "MainLoop()"]:
    if probe not in new_init:
        sys.exit("FATAL: loader framework missing: %s" % probe)

with open(OUT_INIT, "w", encoding="utf-8") as fh:
    fh.write(new_init)

print("wrote %s (%d bytes, %d modules inlined)" % (OUT_INIT, len(new_init), len(MODULES)))
