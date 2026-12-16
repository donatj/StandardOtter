# Standard Otter

<img src="Icon.png" width="128" alt="Standard Otter icon">

Run a command with text on standard input. Edit the input to run it again. Standard output and standard error appear beside the editor.

## Build and run

Standard Otter is a native macOS app. It requires macOS 26 or later and Xcode 26 or later.

```sh
make run
```

`make test` runs the tests. `make build` builds the app for Apple silicon and Intel Macs.

To create a signed and notarized release on your Mac:

```sh
make release
```

This creates a ZIP in `release` named with the Git description of the current commit. The name uses the nearest tag and commit count, or the short commit hash if there are no tags. Without Git history, it uses `unknown`. The app version uses the numeric part of the tag, or `0.0.0` if the nearest tag is not a numeric version. It requires a Developer ID Application certificate with its private key and a `notarytool` keychain profile. The default identity and profile match the imgdedup release process. Override them with `CODESIGN_IDENTITY` and `NOTARY_PROFILE` if needed. The command submits the app to Apple for notarization and attaches the ticket. Upload the resulting ZIP to the GitHub release manually. GitHub Actions builds the app for checks but does not publish releases.

## Usage

Enter a command and its arguments at the bottom of the window. A blank command uses `cat`. Quoted arguments and backslash escapes are supported. The command is launched directly. Pipes, redirects, shell expansion, aliases, and shell functions are not interpreted.

The command runs 700 milliseconds after an input edit. Editing the command alone does not start a run. Use the Run button to run the current command immediately. Each run has a five-second timeout. A run stops if standard output or standard error exceeds 8 MiB. Open run options to choose whether a new run stops earlier runs. By default earlier runs finish silently. Only the newest run updates the output.

Commands run in your home directory by default. Set a working directory in the run options for each window. Relative paths are resolved from your home directory. Changing the directory alone does not start a run.

At startup, the app loads the environment from your configured login shell. Windows open while it loads. Runs wait until loading finishes. If the shell fails or times out, the app uses its inherited environment and shows a warning.

Open windows, input, command, output, window positions, and run options are restored on launch. Restoring a window does not run its command. Closing a window or quitting the app stops its running commands. Once a command and its output finish, any remaining processes in its group are stopped. Commands run with the user's permissions. Cleanup is best effort, especially after a crash or force quit.

The editor uses [CodeEditorView](https://github.com/mchakravarty/CodeEditorView).
