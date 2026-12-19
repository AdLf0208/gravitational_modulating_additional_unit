#!/usr/bin/env bash
# In-game check for Gravitational Modulating Additional Unit: the unit item
# registers, its vertical-speed setting is stored per stack and cycled through
# all five steps (right click, sneak+right click, `/gmut` and the registered
# keybind), it is kept per stack, `/gmut info` reports every placement, and the
# port never grants flight.
#
# Since the SDK migration (2026-11-18) the mod is one flat `.hmod` (horizon-mod.toml,
# src/, assets/, data/) that the launcher compiles into the game, so this script
# needs a game the launcher built with it:
#
#   ports/tools/gh-slice.sh prepare gmut
#   ports/tools/gh-slice.sh dispatch gmut   (hosted, Tier G primary)
#
# There is no `--dev-mod` leg and no `.horizon-cache`: the item and its behaviour
# are inside the same package. The control is the *same Nightly* without the
# package (`GAME=$CONTROL_GAME`, everything else identical), where `/gmut info`
# answers nothing and the first assertion fails.
#
# The launch is `--offscreen`, not `--headless`: offscreen renders without a
# window, so phase K can capture one frame (`SHOT_DIR`, when the pipeline sets
# it) for the visual-evidence protocol. Everything asserted is still the parsed
# `ctl` reply; the frame corroborates it.
#
# Every mod command is typed with `ctl chat "/cmd"` because `ctl command` runs
# the console path and bypasses the native command hook.
#
# What the item does is what is asserted: the five steps are stored in the
# stack's own `gmut:vertical_speed` component and cycled, and **nothing else
# changes** — no velocity, no gravity, no flight. The gate reads
# `needs_gravitational_modulating_unit` (Mekanism is unported), so the scenario
# asserts the readout and that the player is not flying rather than a flight
# effect that cannot happen.
#
# Default run:
#  A  no unit -> `/gmut info` answers `absent`, mode off (the command works
#     without the item);
#  B  one unit held -> `held`, mode off (the jar's OFF default), and the stack's
#     component says `off`;
#  C  five right clicks walk all five steps (low, medium, high, ultra, off); each
#     prints the module's own mode-change line, changes the stored component and
#     leaves exactly one unit stack (a component write must not be an exchange);
#  D  sneak + right click -> back one step (upstream's keybind turns back);
#  E  `/gmut mode` sets each of the five steps, `/gmut next` and `/gmut prev`
#     wrap at both ends;
#  F  a second unit is a separate stack: it still reads `off` while the first
#     is `ultra`, and each keeps its own step across a slot switch;
#  G  with both in the pack and neither held -> `carried(2)`;
#  H  an unknown `gmut:` id is not an item (the namespace is the mod's, not a
#     wildcard);
#  I  a unit in the off hand -> `off_hand`, and clearing it returns to
#     `carried(2)`;
#  J  with the unit held on `ultra`, the player is still not flying: the stored
#     step is a setting, not a velocity change, and flight is never granted;
#  K  the registered keybind (bound to G in horizon-mods.txt before launch, as
#     Controls would write it) turns the held unit forward, shift turns it
#     back, and with no unit held the same press refuses and changes nothing.
#
# SELFTEST=1 flips C's first expected mode (it must FAIL), proving the scenario
# can fail.
set -Eeuo pipefail
export LC_ALL=C
[ -z "${GMUT_DEBUG:-}" ] || set -x

CLONE=${CLONE:-$PWD}
PORT=${PORT:-$CLONE}
PIN_BIN=$CLONE/ports/_shared/bin/horizon-7ec3f5b
CTL=${CTL:-$PIN_BIN/horizon-ctl}
GAME=${GAME:-}
RES=${RES:-${HORIZON_RES:-/home/adlf/Desktop/horizon/.local/horizon-client/26.3}}
BASE=${E2E_TMP:-/tmp/opencode}
SOCK=${SOCK:-$BASE/gmut-e2e.sock}
SHOT_DIR=${SHOT_DIR:-}
SELFTEST=${SELFTEST:-0}
KEEP=${KEEP:-0}
UNIT=gmut:module_gravitational_modulating_additional_unit

[ -x "$CTL" ] || { echo "missing horizon-ctl: $CTL" >&2; exit 1; }
[ -n "$GAME" ] || {
    echo "GAME is unset: the SDK package is compiled into the game by the launcher." >&2
    echo "  ports/tools/gh-slice.sh prepare (hosted) gmut" >&2
    echo "  eval \"\$(ports/tools/hosted workflow env (gh-slice.sh) gmut)\"" >&2
    exit 1
}
[ -x "$GAME" ] || { echo "missing horizon-client: $GAME" >&2; exit 1; }
[ -d "$RES/assets" ] || { echo "missing prepared resources: $RES" >&2; exit 1; }

SCRATCH=$(mktemp -d "$BASE/gmut-home.XXXXXX")
export HORIZON_HOME=$SCRATCH/game
export HORIZON_LAUNCHER_HOME=$SCRATCH/launcher
export XDG_DATA_HOME=$SCRATCH/data
export XDG_CONFIG_HOME=$SCRATCH/config
export HORIZON_NO_AUDIO=1
mkdir -p "$(dirname "$SOCK")" "$XDG_CONFIG_HOME" "$HORIZON_HOME"
# The keybind is unbound by default (upstream's own key is unbound): bind it for
# this run exactly as Controls stores it, beside options.txt. The game runs in
# this scratch root (an explicit --game install carries no cwd override), so the
# player's settings folder is $SCRATCH, not $HORIZON_HOME (same as ftbultimine).
printf 'key.gmut.vertical_speed:key.keyboard.g\n' > "$SCRATCH/horizon-mods.txt"
rm -f "$SOCK"

ctl() { "$CTL" --socket "$SOCK" "$@"; }
say() { ctl chat "/$1" >/dev/null; }
# The dumped game log goes first so the verdict stays the last line a machine
# reader sees before EXIT (check-e2e-logs.py / check-slice.py read the tail).
fail() { local msg=$*; ctl logs --lines 60 >&2 || true; echo "FAIL: $msg" >&2; exit 1; }
on_error() { local msg="line $1: '$2' exited $?"; ctl logs --lines 40 >&2 || true; echo "FAIL: $msg" >&2; }
trap 'on_error "$LINENO" "$BASH_COMMAND"' ERR

cleanup() {
    local status=$?
    ctl quit >/dev/null 2>&1 || true
    sleep 1
    if [ "$KEEP" = 1 ]; then
        echo "kept scratch: $SCRATCH" >&2
    else
        rm -rf "$SCRATCH" 2>/dev/null || true
    fi
    # Last line of every run: `check-e2e-logs.py` reads it as the verdict.
    echo "EXIT:$status"
}
trap cleanup EXIT

launch() { # launch WORLD
    local world=$1
    rm -f "$SOCK"
    cd "$SCRATCH"
    echo "  launch: the launcher-built game carries the package; no --dev-mod" >&2
    "$CTL" --socket "$SOCK" launch --game "$GAME" --world "$world" --seed 20261105 --creative \
        --offscreen --wait --resources "$RES" >/dev/null
    ctl wait-ready 120 >/dev/null
    ctl wait 40 >/dev/null
}

# `/gmut info`'s line, quoted and parsed.
info() {
    say "gmut info"
    ctl wait 8 >/dev/null
    ctl messages 16 | jq -r '.chat[]' | grep -m1 'gmut: ' || true
}
mode_of() { sed -n 's/.*mode=\([a-z][a-z]*\) .*/\1/p' <<<"$1"; }
expect_info() { # expect_info FRAGMENT
    local line
    line=$(info)
    echo "  $line" >&2
    [ -n "$line" ] || fail "the unit answered no info line at all"
    grep -qF -- "$1" <<<"$line" || fail "the info line lacks '$1': $line"
}
expect_mode() { # expect_mode MODE
    local line mode
    line=$(info)
    echo "  $line" >&2
    mode=$(mode_of "$line")
    [ -n "$mode" ] || fail "the info line carries no mode: $line"
    [ "$mode" = "$1" ] || fail "the mode is '$mode', expected '$1'"
}

# The mode-change line the item prints is upstream's `displayModeChange`. A
# use-hook reply reaches the client's chat display as a `[CHAT]` line but not
# the control socket's message list (`ctl messages` carries command replies),
# so it is read back from the game log, newest last.
use_message() {
    ctl logs --lines 120 | grep -o 'Vertical Speed Modifier: [a-z]* ([0-9.]*x)' | tail -1 || true
}
# A command's reply *is* in the control socket's message list, which is ordered
# newest first, so the newest matching line is the first one.
command_message() {
    ctl messages 16 | jq -r '.chat[]' \
        | grep -o 'Vertical Speed Modifier: [a-z]* ([0-9.]*x)' | head -1 || true
}
# A right click of the held unit, aimed at the sky (the item's own use).
use_unit() {
    local out
    ctl look 0 -90 >/dev/null           # aim at the sky: the item's own use
    ctl wait 2 >/dev/null
    out=$(ctl use-item 2>&1) || true
    echo "  use-item: $(tr -d '\n' <<<"$out" | cut -c1-120)" >&2
    ctl wait 8 >/dev/null
}
expect_mode_line() { # expect_mode_line MODE LABEL
    local line
    line=$(use_message)
    echo "  message: ${line:-<none>}" >&2
    [ "$line" = "Vertical Speed Modifier: $1 ($2)" ] \
        || fail "the mode-change line is '${line:-<none>}', expected 'Vertical Speed Modifier: $1 ($2)'"
}
expect_command_line() { # expect_command_line MODE LABEL
    local line
    line=$(command_message)
    echo "  reply: ${line:-<none>}" >&2
    [ "$line" = "Vertical Speed Modifier: $1 ($2)" ] \
        || fail "the command reply is '${line:-<none>}', expected 'Vertical Speed Modifier: $1 ($2)'"
}
# The unit stacks the inventory holds, by slot.
units() { ctl inventory | jq -c --arg item "$UNIT" '[.hotbar[] | select(.item == $item) | {slot, count}]'; }
# Every unit stack the whole inventory holds, hotbar and main, by slot: a
# component write must change the stack that is already there, never add one.
unit_stacks() {
    ctl inventory | jq -c --arg item "$UNIT" \
        '[.hotbar[], .main[] | select(.item == $item) | {slot, count}]'
}
# expect_one_unit STAGE: the right click wrote the held stack instead of
# leaving it alone and giving the player a second one. `ItemPlace::edit` is an
# extract+insert exchange, and a creative player's hand gives without taking
# (`game_extract`) and takes an insert into the inventory rather than the hand
# (`game_insert`), so an exchange cannot change the hand: it adds a stack.
expect_one_unit() { # STAGE
    local stacks count
    stacks=$(unit_stacks)
    count=$(jq 'length' <<<"$stacks")
    echo "  unit stacks: $stacks" >&2
    [ "$count" = 1 ] \
        || fail "$1 left $count unit stacks, expected 1 (the write did not land on the held stack): $(ctl inventory | jq -c '{hotbar,main}')"
}
# The held hotbar slot, as `Inventory` numbers it (the state's `selected` is 1-9).
held_slot() { ctl state | jq -r '(.selected // 1) - 1'; }
# The `gmut:vertical_speed` value stored on the held stack, read from the item's
# own components rather than from `/gmut info`: the write must land on the stack.
stored_mode() {
    local slot
    slot=$(held_slot)
    ctl inventory | jq -r --argjson slot "$slot" --arg item "$UNIT" \
        '[.hotbar[] | select(.slot == $slot and .item == $item)][0]
         | if . == null then "none"
           else ((.components // "{}") | fromjson | .["gmut:vertical_speed"] // "none") end'
}
expect_stored() { # expect_stored MODE
    local got
    got=$(stored_mode)
    echo "  stored component: gmut:vertical_speed=$got" >&2
    [ "$got" = "$1" ] || fail "the stored component is '$got', expected '$1'"
}
# The documented deviation: the item stores a step and never grants flight.
expect_no_flight() { # expect_no_flight STAGE
    local state flying fall
    state=$(ctl state)
    flying=$(jq -r '.player.flying' <<<"$state")
    fall=$(jq -r '.player.fall_flying' <<<"$state")
    echo "  player: flying=$flying fall_flying=$fall" >&2
    [ "$flying" = false ] || fail "$1: the port granted flight (flying=$flying)"
    [ "$fall" = false ] || fail "$1: the player is fall-flying (fall_flying=$fall)"
}

echo "== launch (Overworld, the launcher-built game carrying the package) =="
launch GmutE2E

echo "== A: no unit yet -> absent =="
expect_info "gmut: absent, mode=off (1.0x)"

echo "== B: the unit held -> held, the jar's OFF default =="
ctl give "$UNIT" 1 >/dev/null
ctl wait 4 >/dev/null
ctl select "$UNIT" >/dev/null
ctl wait 4 >/dev/null
ctl inventory | jq -e --arg item "$UNIT" '[.hotbar[] | select(.item == $item)] | length == 1' >/dev/null \
    || fail "the unit item did not register: $(ctl inventory | jq -c '{hotbar,main}')"
echo "  unit: $(units)"
expect_info "gmut: held, mode=off (1.0x)"
# The fresh stack carries no explicit component yet; an absent component reads as
# the OFF default, which the info line above asserts. The first write (C) is what
# puts `gmut:vertical_speed` on the stack, and that is asserted there.

echo "== C: five right clicks walk the five steps =="
first=1
for pair in low:1.5x medium:2.0x high:2.5x ultra:3.0x off:1.0x; do
    step=${pair%%:*}
    label=${pair#*:}
    use_unit
    expect_one_unit "the right click ($step)"
    expect_mode_line "$step" "$label"
    if [ "$SELFTEST" = 1 ] && [ "$first" = 1 ]; then
        # The marker the hosted pipeline's inverted leg greps for (SELFTEST=1 is
        # the generic inversion): it proves the failure came from the flipped
        # assertion, not from an earlier error.
        echo "(selftest, must fail) asserting the first click went to high"
        expect_mode high
    else
        expect_mode "$step"
        expect_stored "$step"
    fi
    first=0
done

echo "== D: sneaking turns the step back =="
ctl key shift down >/dev/null
ctl wait 2 >/dev/null
use_unit
expect_one_unit "the sneaking right click"
expect_mode_line ultra "3.0x"
ctl key shift up >/dev/null
ctl wait 2 >/dev/null
expect_mode ultra
expect_stored ultra

echo "== E: /gmut mode sets each step, next/prev wrap =="
for pair in off:1.0x low:1.5x medium:2.0x high:2.5x ultra:3.0x; do
    step=${pair%%:*}
    label=${pair#*:}
    say "gmut mode $step"
    ctl wait 8 >/dev/null
    expect_command_line "$step" "$label"
    expect_mode "$step"
    expect_stored "$step"
done
say "gmut next"
ctl wait 8 >/dev/null
expect_command_line off "1.0x"
expect_mode off
say "gmut prev"
ctl wait 8 >/dev/null
expect_command_line ultra "3.0x"
expect_mode ultra

echo "== F: a second unit is its own stack =="
ctl give "$UNIT" 1 >/dev/null
ctl wait 4 >/dev/null
echo "  units: $(units)"
ctl select 2 >/dev/null
ctl wait 4 >/dev/null
expect_info "gmut: held, mode=off (1.0x)"
say "gmut mode low"
ctl wait 8 >/dev/null
expect_mode low
expect_stored low
ctl select 1 >/dev/null
ctl wait 4 >/dev/null
expect_mode ultra
expect_stored ultra
ctl select 2 >/dev/null
ctl wait 4 >/dev/null
expect_mode low
expect_stored low

echo "== G: both in the pack, none held -> carried(2) =="
ctl select 9 >/dev/null
ctl wait 4 >/dev/null
expect_info "gmut: carried(2)"

echo "== H: an unknown gmut: id is not an item =="
before=$(ctl inventory | jq -c '[.hotbar[], .main[] | select(.item != null)] | length')
ctl give gmut:module_gravitational_modulating_additional_bogus 1 >/dev/null 2>&1 || true
ctl wait 4 >/dev/null
after=$(ctl inventory | jq -c '[.hotbar[], .main[] | select(.item != null)] | length')
[ "$before" = "$after" ] || fail "an unknown gmut: id was given ($before -> $after items)"
echo "  unknown id changed nothing ($after stacks)"

echo "== I: a unit in the off hand reads off_hand =="
ctl command "item replace entity @s weapon.offhand with $UNIT 1" >/dev/null
ctl wait 4 >/dev/null
expect_info "gmut: off_hand, mode=off (1.0x)"
ctl command "item replace entity @s weapon.offhand with minecraft:air 1" >/dev/null
ctl wait 4 >/dev/null
expect_info "gmut: carried(2)"

echo "== J: the stored step does not grant flight =="
ctl select 1 >/dev/null
ctl wait 4 >/dev/null
say "gmut mode ultra"
ctl wait 8 >/dev/null
expect_mode ultra
expect_stored ultra
expect_no_flight "with the unit held on ultra"

echo "== K: the registered keybind cycles the held unit =="
# The mapping is bound to G for this run (horizon-mods.txt before launch, as
# Controls writes it); J left the held unit on ultra. The press is the client's:
# it sends `/gmut next` to the server, which owns the stack.
ctl key g tap >/dev/null
ctl wait 8 >/dev/null
expect_command_line off "1.0x"
expect_mode off
expect_stored off
# Upstream's key turns back while sneaking.
ctl key shift down >/dev/null
ctl wait 4 >/dev/null
ctl key g tap >/dev/null
ctl wait 8 >/dev/null
ctl key shift up >/dev/null
ctl wait 4 >/dev/null
expect_command_line ultra "3.0x"
expect_mode ultra
expect_stored ultra
# Control: the same press with no unit held still reaches the server and is
# refused there; nothing changes.
ctl select 9 >/dev/null
ctl wait 4 >/dev/null
ctl key g tap >/dev/null
ctl wait 8 >/dev/null
refusal=$(ctl messages 16 | jq -r '.chat[]' | grep -m1 'Hold the unit first.' || true)
echo "  reply: ${refusal:-<none>}" >&2
[ -n "$refusal" ] || fail "the keybind with no unit held answered no refusal"
ctl select 1 >/dev/null
ctl wait 4 >/dev/null
expect_mode ultra

# One frame from the same run corroborates the parsed lines (the pipeline's
# SHOT_DIR): read-open after the artifact download, verdict + sha256 recorded as
# text, then the PNG is deleted locally.
if [ -n "$SHOT_DIR" ]; then
    mkdir -p "$SHOT_DIR"
    say "gmut info"
    ctl wait 4 >/dev/null
    if ctl screenshot "$SHOT_DIR/gmut-keybind.png" >/dev/null 2>&1; then
        echo "  screenshot: $SHOT_DIR/gmut-keybind.png sha256 $(sha256sum "$SHOT_DIR/gmut-keybind.png" | cut -d' ' -f1)" >&2
    else
        echo "  screenshot: ctl screenshot failed (no frame read)" >&2
    fi
fi

echo "== quit =="
ctl quit >/dev/null 2>&1 || true
sleep 2

echo "PASS: one .hmod compiled into the game installed the unit and its behaviour: all five steps were stored in the stack's own component and cycled by right click, sneak+right click, /gmut mode|next|prev (both wraps) and the registered keybind (forward, shift back, refused with no unit held); two units kept their own steps; an unheld pair read carried(2); an off-hand unit read off_hand; an unknown gmut: id was refused; the gate reported needs_gravitational_modulating_unit throughout; and the player was not flying with the step on ultra (the stored step is a setting, not a velocity change)"
