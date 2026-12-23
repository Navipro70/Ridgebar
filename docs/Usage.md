# Subscription limits

Open **AI usage** and choose **Connect** for each source you want. Nothing is connected on first launch. **Edit → Disconnect** cancels the current check and clears that source in Ridgebar. It leaves the original files and logins alone.

## Claude

In **Local cache** mode run **/usage** inside Claude Code and refresh Ridgebar. The displayed time is when Claude Code saved the snapshot. If it is old, run **/usage** again. The plan label is your choice and can be left blank.

Ridgebar reads the cached usage section of ~/.claude.json, or .claude.json inside CLAUDE_CONFIG_DIR if set. It uses the two account-wide windows, including weekly OAuth usage when the main weekly field is absent. A CLI version without a cached usage snapshot will show an instruction to update the source. Local mode reads reset grants in the snapshot when present. It never uses Keychain or makes an Anthropic request.

**Online** uses the default Claude Code login in the macOS Keychain. It sends its access token only to the Anthropic usage endpoint, `api.anthropic.com/api/oauth/usage`, with reset grant reporting enabled. Only select this mode if the default Claude Code account is the one you want. After a denied Keychain request, retry explicitly using Refresh. Ridgebar does not renew or save tokens.

## Codex

**Local sessions** is the default when you choose to connect. Ridgebar looks at up to the last MiB of each of the eight most recently modified rollout files in ~/.codex/sessions. These files can contain conversations. Only usage events from the main Codex quota contribute to the displayed values. The most recent event can belong to a different account if you switch accounts. Complete a turn in Codex to get a new reading.

**Online** is a separate choice. Only this mode reads the Codex access token and optional account ID in ~/.codex/auth.json. It sends them to the fixed [ChatGPT usage endpoint](https://chatgpt.com/backend-api/wham/usage) in request headers. It also checks `/backend-api/wham/rate-limit-reset-credits` on the same host. A failed secondary request can still leave a reset count from the usage summary. It uses an ephemeral session without cookies, HTTP cache, credential storage or redirects. Ridgebar never saves, logs, refreshes or rewrites login tokens. On a sign-in error, sign in through Codex again or switch to local sessions. Ridgebar does not silently switch between these two sources. Both modes respect CODEX_HOME.

The window duration comes from the source in minutes or seconds. **Pro and Pro Lite show just the weekly window whenever it is present**, even if the source also reports a five-hour window. A five-hour window shown on its own keeps its own duration and reset. Other plans show all reported account-wide windows. A dash means the source did not supply the duration or reset.

## Gemini

**Antigravity** runs `agy usage --json` when you opt in. Install the Antigravity CLI in `/opt/homebrew/bin`, `/usr/local/bin` or `~/.local/bin` and sign in there first. The CLI handles Google authentication. Ridgebar uses Gemini’s own five-hour and weekly buckets, calculates the used percentage from the remaining fraction and ignores unrelated model pools. Missing or epoch reset times appear as a dash. The Antigravity model quotas can differ from Gemini Apps. The command does not supply a verified Google AI plan name. Choose the display label yourself.

**Manual** keeps existing entries local. Choose a [Google AI plan](https://one.google.com/about/google-ai-plans/) or leave the generic Google AI label. To add optional five-hour or weekly figures, open **Settings → Usage Limits** in [Gemini](https://gemini.google.com/app) and enter the percentage **used** and the next reset in local time. Update the figures manually as needed. [Google’s guide](https://support.google.com/gemini/answer/16275805?hl=en) explains where to find the limits.

## Timers and reset credits

The default is a compact countdown in local time units. Click **Resets in** to switch to local clock times or hover over a time for the full date. A separate ↺ count shows unexpired reset credits supplied by the source. Open AI usage for expiry and availability. A banked reset can have a cooldown or other restrictions. No badge can mean either no credits or no credit data. Local Codex sessions do not provide the dedicated credit list. Ridgebar never spends a reset. A refresh failure hides cached credits.

All online modes are explicit choices. Provider formats can change. Switching to another mode or disconnecting cancels pending updates. Existing manual Gemini configurations stay manual until changed.

## Refresh and storage

Checks run at startup, every five minutes and when reopening after a minute. Refresh also checks on demand. A check can only show what the selected source reports. A failed check keeps the last unexpired reading with a warning in the detailed view. Passed resets remove the affected rows, leaving a plan label for manual Gemini entries. No percentage is inferred for the next window.

Ridgebar saves connection choices, user-selected plan labels and manually entered Gemini limits in local preferences. Its in-memory readings contain the provider, plan, window, percentage, reset and reading time. The dashboard and widget can show the same limit information. Demo mode uses fixed sample figures and never reads the configured providers or checks them online.
