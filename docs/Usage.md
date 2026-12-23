# Subscription limits

Open **AI usage** and choose **Connect** for each source you want. Nothing is connected on first launch. **Edit → Disconnect** cancels the current check and clears that source in Ridgebar. It leaves the original files and logins alone.

## Claude

Run **/usage** inside Claude Code and refresh Ridgebar. The displayed time is when Claude Code saved the snapshot. If it is old, run **/usage** again. The plan label is your choice and can be left blank.

Ridgebar reads the cached usage section of ~/.claude.json, or .claude.json inside CLAUDE_CONFIG_DIR if set. It uses the two account-wide windows, including weekly OAuth usage when the main weekly field is absent. A CLI version without a cached usage snapshot will show an instruction to update the source. Ridgebar never starts Claude Code, changes its settings, accesses its Keychain entry or makes a request to Anthropic.

## Codex

**Local sessions** is the default when you choose to connect. Ridgebar looks at up to the last MiB of each of the eight most recently modified rollout files in ~/.codex/sessions. These files can contain conversations. Only usage events from the main Codex quota contribute to the displayed values. The most recent event can belong to a different account if you switch accounts. Complete a turn in Codex to get a new reading.

**Online** is a separate choice. Only this mode reads the Codex access token and optional account ID in ~/.codex/auth.json. It sends them to the fixed [ChatGPT usage endpoint](https://chatgpt.com/backend-api/wham/usage) in request headers. It uses an ephemeral session without cookies, HTTP cache, credential storage or redirects. Ridgebar never saves, logs, refreshes or rewrites login tokens. On a sign-in error, sign in through Codex again or switch to local sessions. Ridgebar does not silently switch between these two sources. Both modes respect CODEX_HOME.

The window duration comes from the source in minutes or seconds. **Pro and Pro Lite show just the weekly window whenever it is present**, even if the source also reports a five-hour window. A five-hour window shown on its own keeps its own duration and reset. Other plans show all reported account-wide windows. A dash means the source did not supply the duration or reset.

## Gemini

Choose a [Google AI plan](https://one.google.com/about/google-ai-plans/) or leave the generic Google AI label. To add optional five-hour or weekly figures, open **Settings → Usage Limits** in [Gemini](https://gemini.google.com/app) and enter the percentage **used** and the next reset in local time. Update the figures manually as needed. [Google’s guide](https://support.google.com/gemini/answer/16275805?hl=en) explains where to find the limits.

Ridgebar has no Google login or background Google requests. It does not substitute Gemini CLI usage for Gemini Apps usage or estimate a percentage from your plan.

## Refresh and storage

Checks run at startup, every five minutes and when reopening after a minute. Refresh also checks on demand. A check can only show what the selected source reports. A failed check keeps the last unexpired reading with a warning in the detailed view. Passed resets remove the affected rows, leaving a plan label for Gemini. No percentage is inferred for the next window.

Ridgebar saves connection choices, user-selected plan labels and manually entered Gemini limits in local preferences. Its in-memory readings contain the provider, plan, window, percentage, reset and reading time. The dashboard and widget can show the same limit information. Demo mode uses fixed sample figures and never reads the configured providers or checks them online.
