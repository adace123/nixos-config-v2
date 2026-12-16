-- SPDX-License-Identifier: MIT
--
-- T3 Code threads that need a person, in the OmniShell bar, drawn like T3's own
-- thread list: a round status dot, the provider's mark, and a dim line naming
-- the project and thread.
--
-- Nothing here polls. The `t3-agents` launchd agent reads T3 Code's state
-- database and pushes the rows this list is built from over OmniWM's IPC:
--
--   t3.counts  one "state=N" pair per state present, for the bar
--   t3.rows    one "state<TAB>provider<TAB>label<TAB>target" line per thread
--              that is needs, failed, working or done, with T3's raw provider
--              instance id for the mark below and the thread's
--              "<environment>/<thread>" pair for the click
--
-- `omniwmctl shell set` values last until OmniWM quits, which is why the agent
-- re-pushes them every 30 seconds: a relaunched bar would otherwise list
-- nothing until the next thread changed state.

local T3_BUNDLE = "com.t3tools.t3code"

-- "needs" is a thread blocked on a person — a permission prompt or a question.
-- "done" is one that settled while it was not being looked at; the agent stops
-- reporting it as done once the thread has been visited.
local DOT = 7
local STATE_COLOR = { needs = "warning", failed = "error", working = "accent", done = "success" }
local BAR_COLOR = { needs = "warning", failed = "error", working = "accent", done = "success", idle = "mutedForeground" }
local BAR_ORDER = { "needs", "failed", "working", "done" }
local FACTS_COLOR = "mutedForeground"

-- Clicking a row opens that thread. T3 Code accepts `t3code://threads/<env>/
-- <thread>` and navigates to it (`promptLinkAppPath` in its own bundle) — the two
-- ids are the same pair its web links use, https://app.t3.codes/threads/<env>/
-- <thread>. Luau cannot run a program, but it can hand a URL to the system
-- (`omniwm.open`), which is what makes this a real deep link rather than just
-- raising the app.
--
-- A row without a target (no environment id on disk yet) falls back to the
-- command that opens and focuses the app, which is all the bar could do before.
local OPEN_T3_APP = "notifications open " .. T3_BUNDLE

-- Provider instance id -> the mark, rendered to PNG beside this file from the
-- provider logos (see assets/LICENSE-LobeHub.txt). Aliases cover the driver
-- names T3 uses when no instance id was recorded.
local PROVIDERS = {
    ["claudeAgent"] = "assets/claude.png",
    ["claude"] = "assets/claude.png",
    ["claude-code"] = "assets/claude.png",
    ["codex"] = "assets/codex.png",
    ["pi"] = "assets/pi.png",
    ["omp"] = "assets/omp.png",
}

-- One popout row is the same width for every thread: status column, mark, and
-- the text column get fixed widths instead of sizing to their contents.
local PANEL_WIDTH = 320
local PANEL_PAD = 8
local ROW_WIDTH = PANEL_WIDTH - 2 * PANEL_PAD
local STATUS_WIDTH = 12
local ICON_SIZE = 16
local ROW_PAD = 3
local ROW_GAP = 8
local TEXT_WIDTH = ROW_WIDTH - 2 * ROW_PAD - STATUS_WIDTH - ICON_SIZE - 2 * ROW_GAP

-- Default's bar metrics, reproduced: a top-level widget cannot import the
-- selected style's `lib/look`, and these are what make it sit like its
-- neighbours at any bar height.
local DEFAULT_BAR = { height = 32, backgrounds = false, transparent = false, vertical = false }

local function bar_style(ctx)
    local bar = ctx.data and ctx.data.bar
    return bar and bar.style or DEFAULT_BAR
end

local function scaled(ctx)
    return bar_style(ctx).height / 32
end

-- The frame around one bar item, matching Default's `look.bar`: a capsule when
-- the bar is transparent with Item Backgrounds on, a soft fill when only Item
-- Backgrounds is on, and nothing otherwise.
local function frame(ctx, props)
    local style = bar_style(ctx)
    local scale = scaled(ctx)
    props.h = style.height - 4
    props.gap = props.gap or 5 * scale
    props.pad = props.pad or 4 * scale
    props.radius = 6 * scale
    if props.onClick then
        props.hover = props.hover or "foreground/0.08"
    end

    if style.transparent and style.backgrounds then
        props.pad = 0
        props.radius = props.h / 2
        props.fill = "surface"
        props.border = "border"
        props.borderWidth = 0.5
        local edge = math.max(0, math.round(props.h * 0.3) - props.gap)
        table.insert(props, 1, ui.box{ w = edge, h = 1 })
        props[#props + 1] = ui.box{ w = edge, h = 1 }
    elseif style.backgrounds then
        props.fill = "foreground/0.06"
    end

    if style.vertical then
        return ui.column(props)
    end
    return ui.row(props)
end

local function dot(ctx, color)
    local size = DOT * scaled(ctx)
    return ui.box{ w = size, h = size, radius = size / 2, fill = color }
end

-- The status column: one width whatever the mark, so labels line up.
local function status_cell(ctx, color)
    local scale = scaled(ctx)
    return ui.row{ w = STATUS_WIDTH * scale, h = DOT * scale, pad = 0, gap = 0, dot(ctx, color) }
end

local function provider_cell(ctx, provider)
    local scale = scaled(ctx)
    local mark = PROVIDERS[provider]
    if mark then
        return ui.image{ image = mark, w = ICON_SIZE * scale, h = ICON_SIZE * scale }
    end
    return ui.symbol{ name = "terminal", size = (ICON_SIZE - 1) * scale, color = FACTS_COLOR }
end

-- "needs=2 done=10 working=1" -> { needs = 2, done = 10, working = 1 }
local function counts(ctx)
    local tally = {}
    for state, value in string.gmatch((ctx.data.vars or {})["t3.counts"] or "", "(%a+)=(%d+)") do
        tally[state] = tonumber(value) or 0
    end
    return tally
end

function render(ctx)
    -- T3's mark, then how many threads sit in each state that is present.
    local scale = scaled(ctx)
    local tally = counts(ctx)
    local props = {
        key = "t3-agents",
        gap = 4 * scale,
        onClick = ui.popout,
        cursor = "pointer",
    }
    props[#props + 1] = ui.icon{
        app = T3_BUNDLE,
        placeholder = "terminal",
        w = 16 * scale,
        h = 16 * scale,
    }

    for _, state in BAR_ORDER do
        local n = tally[state] or 0
        if n > 0 then
            props[#props + 1] = dot(ctx, BAR_COLOR[state])
            props[#props + 1] = ui.text{
                text = tostring(n),
                size = 12.5 * scale,
                weight = "medium",
                color = BAR_COLOR[state],
                reserve = "00",
            }
        end
    end

    return frame(ctx, props)
end

local function row_click(target)
    if target and target ~= "" then
        return function()
            omniwm.open("t3code://threads/" .. target)
        end
    end
    return OPEN_T3_APP
end

-- One group: a dim header and its rows — status dot, provider mark, then the
-- label the agent composed as "project · thread".
local function section(ctx, title, state, entries, scale)
    local color = STATE_COLOR[state]
    local rows = {
        gap = 2 * scale,
        pad = 0,
        key = "t3-section-" .. state,
    }

    rows[#rows + 1] = ui.row{
        key = "t3-header-" .. state,
        w = ROW_WIDTH * scale,
        h = 26 * scale,
        -- Same inset as a row, so the status dots stack in one column.
        pad = ROW_PAD * scale,
        gap = 6 * scale,
        align = "center",
        status_cell(ctx, color),
        ui.text{ text = title, size = 11.5 * scale, weight = "medium", color = color },
        ui.text{ text = tostring(#entries), size = 11.5 * scale, color = FACTS_COLOR },
    }

    for i, entry in entries do
        local row = {
            key = "t3-row-" .. state .. "-" .. i,
            w = ROW_WIDTH * scale,
            h = 26 * scale,
            pad = ROW_PAD * scale,
            gap = ROW_GAP * scale,
            radius = 7 * scale,
            hover = "foreground/0.06",
            cursor = "pointer",
            onClick = row_click(entry.target),
            help = entry.label,
        }
        row[#row + 1] = status_cell(ctx, color)
        row[#row + 1] = provider_cell(ctx, entry.provider)
        row[#row + 1] = ui.text{
            text = entry.label,
            size = 12.5 * scale,
            color = if state == "done" then FACTS_COLOR else "foreground",
            maxWidth = TEXT_WIDTH * scale,
            lines = 1,
        }
        rows[#rows + 1] = ui.row(row)
    end

    return ui.column(rows)
end

function popout(ctx)
    local showDone = ctx.select("settings", "showDone") ~= false
    local scale = scaled(ctx)

    local lists = { needs = {}, failed = {}, working = {}, done = {} }
    for line in string.gmatch((ctx.data.vars or {})["t3.rows"] or "", "[^\n]+") do
        local state, provider, label, target = string.match(line, "^(%a+)\t([^\t]*)\t(.*)\t([^\t]*)$")
        if lists[state] and (state ~= "done" or showDone) then
            lists[state][#lists[state] + 1] = { provider = provider, label = label, target = target }
        end
    end

    local panel = {
        gap = 6 * scale,
        pad = PANEL_PAD * scale,
        w = PANEL_WIDTH * scale,
        radius = 16 * scale,
        material = "glass",
    }

    -- What wants a person first, then what needs attention, then the rest.
    local shown = 0
    for _, group in ipairs({
        { "Needs you", "needs" },
        { "Failed", "failed" },
        { "Working", "working" },
        { "Done", "done" },
    }) do
        local entries = lists[group[2]]
        if #entries > 0 then
            shown = shown + #entries
            panel[#panel + 1] = section(ctx, group[1], group[2], entries, scale)
        end
    end
    if shown == 0 then
        panel[#panel + 1] = ui.text{
            text = "No T3 thread is running or needs you.",
            size = 12 * scale,
            color = FACTS_COLOR,
        }
    end

    return ui.column(panel)
end
