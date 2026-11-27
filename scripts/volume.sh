#!/usr/bin/env bash
echo "qst! meta Volume, 3.0.0, GitanElyon, Minimal volume flyout: bar, mute, outputs, inputs."
set -euo pipefail

SCRIPT_NAME="volume"
RAW="$*"

command_exists() { command -v "$1" >/dev/null 2>&1; }

trim() {
    local v="$1"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    printf '%s' "$v"
}

sanitize_text() {
    local v="$1"
    v="${v//$'\n'/ }"
    v="${v//|/¦}"
    printf '%s' "$v"
}

short_name() {
    local d="$1"
    d="${d% (Stereo)}"
    d="${d% (Mono)}"
    if [[ "$d" == *" Controller "* ]]; then
        d="${d##* Controller }"
    fi
    d="$(trim "$d")"
    printf '%s' "$d"
}

volume_bar() {
    local v="$1" width=20 capped filled empty i
    if (( v < 0 )); then v=0; fi
    if (( v > 150 )); then v=150; fi
    capped="$v"
    if (( capped > 100 )); then capped=100; fi
    filled=$(( (capped*width + 50) / 100 ))
    empty=$(( width - filled ))
    printf '['
    for ((i=0; i<filled; i++)); do printf '█'; done
    for ((i=0; i<empty; i++)); do printf '░'; done
    printf ']'
    if (( v > 100 )); then printf '+'; fi
    return 0
}

if ! command_exists wpctl; then
    echo "qst! title  Volume "
    echo "qst! action None"
    echo "qst! item  wpctl not found (needs PipeWire/WirePlumber)|noop|None @meta:nonselectable=true @meta:center=true"
    exit 0
fi

STATUS="$(wpctl status 2>/dev/null || true)"

declare -a SINK_IDS=() SRC_IDS=()
declare -A SINK_NAMES=() SRC_NAMES=()
DEF_SINK="" DEF_SRC=""

load_devices() {
    local mode="" in_audio=0 line id rest def name
    while IFS= read -r line; do
        if [[ "$line" =~ ^[[:space:]]*Audio[[:space:]]*$ ]]; then in_audio=1; mode=""; continue; fi
        if [[ "$line" =~ ^[[:space:]]*Video[[:space:]]*$ ]]; then in_audio=0; mode=""; continue; fi
        if (( in_audio )); then
            if [[ "$line" == *"Sinks:"* ]]; then mode="sink"; continue; fi
            if [[ "$line" == *"Sources:"* ]]; then mode="src"; continue; fi
            if [[ "$line" == *"Filters:"* ]]; then mode=""; continue; fi
            if [[ -n "$mode" && "$line" =~ ([0-9]+)\.[[:space:]]*(.+) ]]; then
                id="${BASH_REMATCH[1]}"
                rest="${BASH_REMATCH[2]}"
                def=0
                if [[ "$line" =~ \*[[:space:]]*${id}\. ]]; then def=1; fi
                name="${rest%%\[vol:*}"
                name="$(trim "$name")"
                if [[ -z "$id" || -z "$name" ]]; then continue; fi
                if [[ "$mode" == "sink" ]]; then
                    SINK_IDS+=("$id")
                    SINK_NAMES["$id"]="$name"
                    if (( def )); then DEF_SINK="$id"; fi
                else
                    SRC_IDS+=("$id")
                    SRC_NAMES["$id"]="$name"
                    if (( def )); then DEF_SRC="$id"; fi
                fi
            fi
        fi
    done <<< "$STATUS"
}

load_devices

get_vm() {
    local id="$1" out raw pct=0 muted=0
    out="$(wpctl get-volume "$id" 2>/dev/null || true)"
    if [[ "$out" =~ Volume:[[:space:]]*([0-9.]+) ]]; then
        raw="${BASH_REMATCH[1]}"
        pct="$(awk -v v="$raw" 'BEGIN { printf("%d", (v*100)+0.5) }')"
        if [[ "$out" == *"[MUTED]"* ]]; then muted=1; fi
        printf '%s %s' "$pct" "$muted"
        return 0
    fi
    printf -- '-1 0'
}

default_nick() {
    local n="${SINK_NAMES[$DEF_SINK]:-}"
    n="$(short_name "$n")"
    if [[ -z "$n" ]]; then printf 'default output'; else printf '%s' "$n"; fi
}

render_main() {
    local tip="${1:-}" vol mute nick bar
    read -r vol mute < <(get_vm "@DEFAULT_AUDIO_SINK@") || true
    nick="$(default_nick)"
    if [[ "$vol" == "-1" ]]; then
        echo "qst! title  Volume "
        echo "qst! action None"
        echo "qst! item  Volume status unavailable|noop|None @meta:nonselectable=true @meta:center=true"
        return 0
    fi
    if [[ "$mute" == "1" ]]; then
        echo "qst! title  Volume ${vol}% [MUTED] - $(sanitize_text "$nick")"
    else
        echo "qst! title  Volume ${vol}% - $(sanitize_text "$nick")"
    fi
    echo "qst! action Execute,RefreshResults"
    bar="$(volume_bar "$vol")"
    if [[ "$mute" == "1" ]]; then
        echo "qst! item  ${vol}% ${bar} [MUTED]|noop|None @meta:nonselectable=true @meta:center=true"
        echo "qst! item  Unmute|wpctl set-mute @DEFAULT_AUDIO_SINK@ 0|Execute,RefreshResults"
    else
        echo "qst! item  ${vol}% ${bar}|noop|None @meta:nonselectable=true @meta:center=true"
        echo "qst! item  Mute|wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle|Execute,RefreshResults"
    fi
    echo "qst! item  ----------|noop|None @meta:nonselectable=true @meta:center=true @meta:dim=true"
    echo "qst! item  Outputs|volume out|SetSearchQuery @meta:permanent=true"
    echo "qst! item  Inputs|volume in|SetSearchQuery @meta:permanent=true"
    if [[ -n "$tip" ]]; then
        echo "qst! item  $(sanitize_text "$tip")|noop|None @meta:nonselectable=true @meta:center=true @meta:dim=true"
    fi
}

render_outputs() {
    local filter="${1:-}" fl="${1,,}" id name sname vol mute label shown=0
    echo "qst! title  Volume - Outputs"
    echo "qst! action Execute,ResetPrompt,RefreshResults"
    echo "qst! item  ← Back to volume|← Back to volume|PopLastToken @meta:permanent=true"
    if (( ${#SINK_IDS[@]} == 0 )); then
        echo "qst! item  No output devices found|noop|None @meta:nonselectable=true @meta:center=true"
        return 0
    fi
    for id in "${SINK_IDS[@]}"; do
        name="${SINK_NAMES[$id]:-$id}"
        if [[ -n "$filter" ]]; then
            if [[ "$id" != "$filter" && "${name,,}" != *"$fl"* ]]; then continue; fi
        fi
        shown=1
        read -r vol mute < <(get_vm "$id") || true
        sname="$(sanitize_text "$(short_name "$name")")"
        if [[ "$vol" == "-1" ]]; then label="${sname}"; elif [[ "$mute" == "1" ]]; then label="${sname} [${vol}% MUTED]"; else label="${sname} [${vol}%]"; fi
        if [[ "$id" == "$DEF_SINK" ]]; then
            echo "qst! item  ${label} *|noop|None @meta:nonselectable=true @meta:active=true @meta:center=true"
        else
            echo "qst! item  ${label}|wpctl set-default ${id}|Execute,ResetPrompt,RefreshResults"
        fi
    done
    if (( shown == 0 )); then
        echo "qst! item  No output matches '$(sanitize_text "$filter")'|noop|None @meta:nonselectable=true @meta:center=true"
    fi
}

render_inputs() {
    local filter="${1:-}" fl="${1,,}" id name sname vol mute label shown=0
    echo "qst! title  Volume - Inputs"
    echo "qst! action Execute,ResetPrompt,RefreshResults"
    echo "qst! item  ← Back to volume|← Back to volume|PopLastToken @meta:permanent=true"
    if (( ${#SRC_IDS[@]} == 0 )); then
        echo "qst! item  No input devices found|noop|None @meta:nonselectable=true @meta:center=true"
        return 0
    fi
    for id in "${SRC_IDS[@]}"; do
        name="${SRC_NAMES[$id]:-$id}"
        if [[ -n "$filter" ]]; then
            if [[ "$id" != "$filter" && "${name,,}" != *"$fl"* ]]; then continue; fi
        fi
        shown=1
        read -r vol mute < <(get_vm "$id") || true
        sname="$(sanitize_text "$(short_name "$name")")"
        if [[ "$vol" == "-1" ]]; then label="${sname}"; elif [[ "$mute" == "1" ]]; then label="${sname} [${vol}% MUTED]"; else label="${sname} [${vol}%]"; fi
        if [[ "$id" == "$DEF_SRC" ]]; then
            echo "qst! item  ${label} *|noop|None @meta:nonselectable=true @meta:active=true @meta:center=true"
        else
            echo "qst! item  ${label}|wpctl set-default ${id}|Execute,ResetPrompt,RefreshResults"
        fi
    done
    if (( shown == 0 )); then
        echo "qst! item  No input matches '$(sanitize_text "$filter")'|noop|None @meta:nonselectable=true @meta:center=true"
    fi
}

render_set() {
    local target="$1"
    if (( target > 150 )); then target=150; fi
    if (( target < 0 )); then target=0; fi
    echo "qst! title  Volume "
    echo "qst! action Execute,RefreshResults"
    echo "qst! item  Set to ${target}%|wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ ${target}%|Execute,RefreshResults"
}

render_adjust() {
    local delta="$1" n abs
    if [[ "$delta" == +* ]]; then
        n="${delta#+}"
        echo "qst! title  Volume "
        echo "qst! action Execute,RefreshResults"
        echo "qst! item  Increase ${n}%|wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ ${n}%+|Execute,RefreshResults"
    else
        abs="${delta#-}"
        echo "qst! title  Volume "
        echo "qst! action Execute,RefreshResults"
        echo "qst! item  Decrease ${abs}%|wpctl set-volume -l 1.5 @DEFAULT_AUDIO_SINK@ ${abs}%-|Execute,RefreshResults"
    fi
}

render_mute_toggle() {
    local vol mute nick
    read -r vol mute < <(get_vm "@DEFAULT_AUDIO_SINK@") || true
    nick="$(default_nick)"
    echo "qst! title  Volume "
    echo "qst! action Execute,RefreshResults"
    if [[ "$mute" == "1" ]]; then
        echo "qst! item  Unmute ($(sanitize_text "$nick"))|wpctl set-mute @DEFAULT_AUDIO_SINK@ 0|Execute,RefreshResults"
    else
        echo "qst! item  Mute ($(sanitize_text "$nick"))|wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle|Execute,RefreshResults"
    fi
}

render_unmute() {
    local nick
    nick="$(default_nick)"
    echo "qst! title  Volume "
    echo "qst! action Execute,RefreshResults"
    echo "qst! item  Unmute ($(sanitize_text "$nick"))|wpctl set-mute @DEFAULT_AUDIO_SINK@ 0|Execute,RefreshResults"
}

render_help() {
    echo "qst! title  Volume Help"
    echo "qst! action None"
    echo "qst! item  volume          bar + mute + outputs + inputs|volume|None @meta:nonselectable=true"
    echo "qst! item  volume 75       set volume 0-150|volume 75|None @meta:nonselectable=true"
    echo "qst! item  volume +10      increase volume|volume +10|None @meta:nonselectable=true"
    echo "qst! item  volume -10      decrease volume|volume -10|None @meta:nonselectable=true"
    echo "qst! item  volume mute     toggle mute|volume mute|None @meta:nonselectable=true"
    echo "qst! item  volume out      list outputs (needs space)|volume out |None @meta:nonselectable=true"
    echo "qst! item  volume in       list inputs (needs space)|volume in |None @meta:nonselectable=true"
}

handle_query() {
    local q head payload hl
    q="$(trim "$1")"

    # Loader-style: strip a leading script name if present, so both
    # "volume out" and bare "out" work. Like loader.sh, commands only
    # split on a separating space.
    local ql="${q,,}"
    if [[ "$ql" == "volume" ]]; then
        q=""
    elif [[ "$ql" == volume[[:space:]]* ]]; then
        q="$(trim "${q:6}")"
    fi

    if [[ -z "$q" ]]; then render_main; return 0; fi

    if [[ "$q" == *" "* ]]; then
        head="${q%% *}"
        payload="$(trim "${q#* }")"
        hl="${head,,}"
        case "$hl" in
            h|help|-h|--help) render_help; return 0 ;;
            mute|m|toggle) render_mute_toggle; return 0 ;;
            unmute|um) render_unmute; return 0 ;;
            out|output|outputs) render_outputs "$payload"; return 0 ;;
            in|input|inputs|mic|mics|microphone) render_inputs "$payload"; return 0 ;;
        esac
        if [[ "$head" =~ ^[0-9]+$ ]]; then render_set "$head"; return 0; fi
        if [[ "$head" =~ ^\+[0-9]+$ ]]; then render_adjust "$head"; return 0; fi
        if [[ "$head" =~ ^-[0-9]+$ ]]; then render_adjust "$head"; return 0; fi
        render_main
        return 0
    fi

    # Single token, no separating space: only exact commands work.
    hl="${q,,}"
    if [[ "$q" =~ ^[0-9]+$ ]]; then render_set "$q"; return 0; fi
    if [[ "$q" =~ ^\+[0-9]+$ ]]; then render_adjust "$q"; return 0; fi
    if [[ "$q" =~ ^-[0-9]+$ ]]; then render_adjust "$q"; return 0; fi
    case "$hl" in
        h|help|-h|--help) render_help; return 0 ;;
        mute|m|toggle) render_mute_toggle; return 0 ;;
        unmute|um) render_unmute; return 0 ;;
        out|output|outputs) render_outputs ""; return 0 ;;
        in|input|inputs|mic|mics|microphone) render_inputs ""; return 0 ;;
        +|-) render_main "Type +N / -N (e.g. +10) and N 0-150 (e.g. 75)"; return 0 ;;
    esac
    # Glued command without its separating space, e.g. "outHDMI".
    if [[ "$hl" =~ ^(out|output|outputs|in|input|inputs|mute|help)([^[:space:]].+)$ ]]; then
        render_main "Did you mean '${BASH_REMATCH[1]} ${BASH_REMATCH[2]}'? Add a space after '${BASH_REMATCH[1]}'"
        return 0
    fi
    render_main
}

handle_query "$RAW"
