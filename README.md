# Elwood — Clipboard Bridge for AI

Paste images from your Mac clipboard into a remote AI coding agent session over SSH.

When you press **Ctrl+V** in iTerm2 while SSH'd into a remote server, this script:
1. Checks your Mac clipboard for an image
2. SCPs it to `/tmp/` on the remote server
3. Types `@/tmp/.../image.png` into the agent's prompt

If no image is found (text clipboard), normal Ctrl+V behavior is preserved.

## Supported AI Coding Agents

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) — Anthropic's CLI coding agent

## Requirements

- **macOS** with [iTerm2](https://iterm2.com/) (3.3+)
- **pngpaste**: `brew install pngpaste`
- **SSH key-based auth** to your remote servers (already working if you're SSH'd in)

## Installation

### 1. Install pngpaste

```bash
brew install pngpaste
```

### 2. Enable iTerm2 Python API

1. Open iTerm2
2. Go to **Settings > General > Magic**
3. Check **"Enable Python API"**

### 3. Install the iTerm2 Python runtime

Go to **Scripts > Manage > Install Python Runtime** and wait for it to finish.

### 4. Install the script

```bash
# Create the AutoLaunch directory if it doesn't exist
mkdir -p ~/Library/Application\ Support/iTerm2/Scripts/AutoLaunch/

# Copy the script
cp elwood_clipboard_bridge.py ~/Library/Application\ Support/iTerm2/Scripts/AutoLaunch/
```

### 5. Configure the Ctrl+V key binding

1. Open iTerm2 **Settings > Keys > Key Bindings**
2. Click the **+** button to add a new binding
3. Set:
   - **Keyboard Shortcut:** Press Ctrl+V
   - **Action:** "Invoke Script Function..."
   - **Function:** `elwood_clipboard_bridge(session_id: id)`
4. Click **OK**

### 6. Restart iTerm2

The script auto-launches when iTerm2 starts.

## Usage

1. Copy an image on your Mac (screenshot, browser image, etc.)
2. SSH into a remote server and start your AI coding agent (e.g., Claude Code)
3. Press **Ctrl+V**
4. The image is transferred and `@/tmp/.elwood-img-xxxx/image.png` appears in your prompt

## How It Works

```
Ctrl+V pressed
      │
      ▼
iTerm2 key binding intercepts (key NOT sent to terminal)
      │
      ▼
Python script checks Mac clipboard for image (via pngpaste)
      │
 ┌────┴──────┐
 │ Image     │ No image
 │           │
 ▼           ▼
Is SSH?     Send normal Ctrl+V
 │           to terminal
 ▼
SCP image to remote /tmp/
 │
 ▼
Type "@/tmp/.../image.png" into terminal
```

## SSH Host Detection

The script detects the remote host using (in order):
1. **iTerm2 shell integration variables** — uses `hostname`/`user` session variables if available
2. **Session title parsing** — extracts `user@host` from the terminal title (e.g., `azureuser@app001: ~/dev (ssh)`)
3. **Job/command line parsing** — detects `ssh` in the running command

Shell integration is **not required**. Most SSH sessions already include `user@host` in the terminal title, which Strategy 2 picks up automatically.

## Limitations

- **No native `[Image #1]`** — uses `@/path` file reference instead of the native image paste display. The image is still included in the conversation.
- **Direct SSH only** — jump hosts / ProxyCommand may not detect the correct final host.
- **iTerm2 only** — does not work in Terminal.app, Alacritty, Kitty, etc.
- **Requires `pngpaste`** — Homebrew dependency for clipboard image extraction.

## Troubleshooting

**"No function registered" error on Ctrl+V:**
- The Python runtime is not installed. Go to **Scripts > Manage > Install Python Runtime**, then restart iTerm2.

**Ctrl+V does nothing:**
- Verify the script is running: iTerm2 > Scripts menu > check for `elwood_clipboard_bridge`
- Verify the key binding is set: Settings > Keys > Key Bindings
- Check the script console: iTerm2 > Scripts > Manage > Console

**SCP fails silently:**
- Ensure SSH key-based auth works: `ssh user@host echo ok`
- Check that `BatchMode=yes` SSH works (no password prompts)

**Wrong host detected (SCP to local machine instead of remote):**
- Check the script console for the detected `remote_host`
- The script extracts `user@host` from the session title — ensure your terminal title shows the SSH target

**Image not detected:**
- Verify pngpaste works: `pngpaste /tmp/test.png && echo ok`
- Ensure you actually copied an image (not a file or text)

**Collecting diagnostics for a bug report:**

Run the diagnostic script on your Mac:
```bash
./collect_diagnostics.sh
```
This produces a `diagnostics.tar.gz` with system info, iTerm2 config, script installation status, dependency checks, and key binding configuration. Attach it when reporting issues.

## License

[ISC License](LICENSE) — Copyright 2026 Mark A. Garcia
