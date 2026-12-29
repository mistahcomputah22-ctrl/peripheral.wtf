#!/usr/bin/env python3
# gen_loader.py — builds the consolidated peripheral.wtf init.lua
#
# Reads every module file verbatim and embeds its source as a Lua long-bracket
# string chunk, then assembles init.lua:
#   * ui/library.lua first (raw script; exports getgenv().library)
#   * then the remaining core/module files compiled with loadstring()
#   * ui/setup.lua last
# MainLoop()/Cleanup() and the final getgenv() export are carried over from the
# current consolidated init.lua untouched. No readfile() is used anywhere: the
# executor's readfile resolves from its own download cache rather than real disk,
# so newly added module files were missing with "Module file not found".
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

# --- Head: everything before the INLINE table -------------------------------
anchor_head = "local INLINE = {"
idx_head = current.find(anchor_head)
if idx_head < 0:
    sys.exit("FATAL: anchor 'local INLINE = {' not found in current init.lua")
pre = current[:idx_head]

# --- Tail: everything from loadInline() to EOF ------------------------------
anchor_tail = "local function loadInline(name)"
idx_tail = current.find(anchor_tail)
if idx_tail < 0:
    sys.exit("FATAL: anchor 'local function loadInline(name)' not found in current init.lua")
post = current[idx_tail:]

# --- Middle: inline table ---------------------------------------------------
# NOTE: `pre` cuts before the anchor line, so the anchor must be re-emitted
# here. Dropping it leaves the first entry as a bare statement and the file
# fails to compile with "Expected identifier ... got '['".
middle_lines = [
    "local INLINE = {",
]
for rel in MODULES:
    opener, content, closer = embed(read_source(rel))
    middle_lines.append('    ["%s"] = %s' % (rel, opener))
    middle_lines.append(content)
    middle_lines.append(closer + ",")
middle_lines.append("}")

middle = "\n".join(middle_lines) + "\n"

new_init = pre + middle + post

# --- Self-verification: every embedded source must round-trip verbatim ------
missing = []
for rel in MODULES:
    source = read_source(rel)
    if source not in new_init:
        missing.append(rel)
if missing:
    sys.exit("FATAL: sources not embedded verbatim: %s" % ", ".join(missing))

for probe in ["local INLINE = {", "local function loadInline(name)",
              "local function MainLoop()", "local function Cleanup()",
              "getgenv().CheatLoaded = true", "getgenv().PERIPHERAL_CTX = Ctx",
              "Ctx.UI.SetupUI()", "MainLoop()"]:
    if probe not in new_init:
        sys.exit("FATAL: loader framework missing: %s" % probe)

with open(OUT_INIT, "w", encoding="utf-8") as fh:
    fh.write(new_init)

print("wrote %s (%d bytes, %d modules inlined)" % (OUT_INIT, len(new_init), len(MODULES)))
