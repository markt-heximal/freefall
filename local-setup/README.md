# Freefall on our own model server

This folder sets up Freefall on a Mac so it uses a model on one of our own machines, for example
Nemotron 3.5 Super VL in LM Studio on a DGX Spark. Your screen goes only to that machine,
and your voice is turned into text on the Mac. Nothing goes to an outside AI company.

## What you need

- An Apple silicon Mac on macOS 14 or later. Intel Macs are not supported.
- The Command Line Tools (`xcode-select --install`) and uv (`brew install uv`).
- SSH key login to the model server, with LM Studio running there and a model that can read
  images loaded (it shows as "vlm" in LM Studio).

## Steps

1. Get the code:
   ```sh
   git clone https://github.com/markt-heximal/freefall ~/Projects/freefall
   cd ~/Projects/freefall
   ```
2. Log in to the server once by hand: `ssh <server>`. Check the fingerprint it shows against the
   server's own (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` on the server), then answer yes.
3. Run the setup (about 5 minutes the first time):
   ```sh
   local-setup/mac-setup.sh --server <server>
   ```
   Add `--model <name>` if the model has a different name in LM Studio than `nemotron`.
4. Open `app/build/Freefall.app` and follow the steps the script prints at the end: pick **Local** (the app has no LM Studio choice, and
   it may preselect ChatGPT if you are signed in to Codex; change it before accepting),
   pick the speech model, and allow Freefall under Screen Recording, Accessibility and Microphone.

## What the script does

- Checks the Mac, the SSH login, and that LM Studio lists the model.
- Builds Freefall from this code (each Mac builds its own copy; builds run only on the Mac that made them).
- Downloads the Whisper Turbo speech model, checked against its published fingerprint.
- Writes `~/.config/freefall/config.toml`, keeping a backup of any older one.
- Installs a login item, `local.freefall.tunnel`, that keeps an SSH tunnel to the server open.

## Notes

- **Why "Local":** the app only offers Ollama as its own-machine choice. LM Studio answers the same
  requests, so the settings point "Local" at the tunnel and name the model; the settings file's model
  wins whenever the app picks Local.

- **Speech model:** Freefall's recommended Parakeet speech model fails to download in 0.3.0
  (upstream issue #1720). Whisper Turbo works. Switch back once upstream fixes it.
- **Thinking off:** the settings tell the model to answer without thinking first. With Nemotron
  that cut a simple picture question from 3.4 seconds to 0.5 seconds.
- **Getting upstream updates:** `git fetch upstream && git merge upstream/main`, then run the setup again.
  Don't use the app's own update button: it would swap this build for the public download.
- **Removing the tunnel:** `launchctl bootout gui/$(id -u)/local.freefall.tunnel && rm ~/Library/LaunchAgents/local.freefall.tunnel.plist`
