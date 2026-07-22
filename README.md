# Saylo

Saylo is a tiny native macOS writing helper for testing a fast floating composer workflow:

1. Click into any input box in another app.
2. Press `Cmd + Shift + Y`.
3. Type Chinese, a reply intent, or a short workplace note in the floating input bar.
4. Edit the English result.
5. Press `Shift + Enter` or `Paste` to paste the English back into the original input.

Translation and reply drafting use an OpenAI-compatible Chat Completions API. Configure the provider, base URL, model, and API key from `Settings`; no API key is stored in source code.

## Run

```bash
./run.sh
```

`run.sh` builds and opens a real macOS `.app` bundle at:

```text
build/TranslatorPopupDemo.app
```

The app also adds a `Saylo` item in the macOS menu bar. If the global shortcut does not respond, open the composer from that menu item.

## Settings

Open `Settings` from the popup gear icon or the `Saylo` menu bar item.

Settings include:

- Keyboard shortcut recorder, defaulting to `Cmd + Shift + Y`
- Optional `Double Space` typing trigger
- Provider preset: `DeepSeek`, `OpenAI`, or `Custom`
- Base URL, for example `https://api.deepseek.com` or `https://api.openai.com/v1`
- Model name
- API key
- History saving, saved content, and retention period

The prototype stores these settings locally in app preferences so it does not trigger macOS Keychain prompts. For a production/open-source release, move the key storage behind a configurable secure storage adapter.

## Shortcut

```text
Cmd + Shift + Y
```

You can record a custom global shortcut in `Settings`. `Double Space` is available as an optional typing trigger, separate from the registered keyboard shortcut. The `Saylo` menu bar item also includes `Reset Shortcut to Cmd+Shift+Y` as a recovery action.

Chinese input is translated after a 1.2s debounce, with a small loading spinner only while the API request is running. Very short input under 4 characters does not auto-translate; press `Enter` in the Chinese field to translate immediately. Draft text is persisted across closing/reopening the popup and is cleared only after a paste/insert action is prepared successfully.

History saving is off by default. Enable it in `Settings -> Storage`, then choose whether to save English only or Chinese + English, how long entries should be retained, and whether History should blur on open. The shield button in the popup turns on Private mode for the current session and skips history even when saving is enabled.

Inside the popup:

- `Shift + Enter`: paste the English result back
- `Enter` in the Chinese field: translate immediately
- `Cmd + Enter`: polish the Chinese text, then translate the polished Chinese
- `Option + Enter` in the Chinese field: insert a newline
- Shield button: toggle Private mode so the current text is not saved to history
- `回复`: generate three direct workplace reply options
- `轻松梗`: generate three more casual Slack/Lark-style reply options
- `讲解`: generate a short learning card with sentence pattern, grammar, vocabulary, common mistake, and reusable phrasing
- `Esc`: close the popup

## macOS Permissions

Paste-back uses synthetic keyboard events to send `Cmd + V` to the previous app.

The app no longer prompts for Accessibility permission on launch. If the popup opens but paste-back does nothing, enable Accessibility permission manually:

`System Settings -> Privacy & Security -> Accessibility`

During this demo, that is usually `Terminal`, `iTerm`, or `Codex`.

If you launch the `.app` bundle directly, grant permission to `Saylo`.

## Notes

- The demo temporarily puts the English result on the clipboard, sends `Cmd + V`, then restores your previous text clipboard.
- Rich editors such as Lark, Slack, Notion, and browser input boxes are exactly the kind of places this paste-based approach is meant to test.
