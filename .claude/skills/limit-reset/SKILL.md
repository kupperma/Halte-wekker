---
name: limit-reset
description: Use when the user tells you when their usage or spend limit resets ("11:29 reset", "next reset 18:19", "u reset at …"), or says background agents stopped on the limit. Schedules a wake-up just after the reset and resumes every stopped agent so work carries on by itself.
---

# Limit reset

The user's usage limit resets every 5–6 hours. Background agents that hit it stop with a "spend limit" / "usage limit" error. This skill makes sure they continue on their own after the reset.

## When the user gives a reset time

1. **Read the time.** It is the user's local time (Europe/Amsterdam unless they say otherwise). If the time has already passed today, it means tomorrow.
2. **Schedule one wake-up a minute after the reset.** Use `send_later` with `at` set to `<date>T<HH:MM+1>:00[Europe/Amsterdam]`, `initiation: human_request`, and the name "Resume agents after <time> reset". Write the message so it lists each running agent by what it is doing, and asks you to resume any that stopped.
3. **Turn on a fallback.** If an hourly "resume agents" scheduled task exists (`list_triggers`), enable it while agents are running. If none exists and agents run for a long time, create one at minute 41 every hour that fires into this session.
4. **Confirm in one line:** "Wake-up set for <time+1>; I'll resume <n> agents."

## When the wake-up fires (or the user says "it reset")

1. For every background agent you started that is not finished: if it stopped on the limit, resume it with `SendMessage` to its agent id. Use a short message: "Limit reset, continue where you left off."
2. If the resume fails on the limit again, the reset hasn't happened yet. Schedule another `send_later` 60 minutes later and stop.
3. If nothing was stopped, say nothing more than one line about what is still running.
4. Once no agents are running, disable the hourly fallback task.

## Rules

- Never start new work just because a wake-up fired. Only resume what was already running.
- Never mention internal agent ids or tool names to the user. Name agents by their job.
- Follow the user's reply style (e.g. caveman mode) when reporting.
