# Standard Otter

<img src="Icon.png" width="128" alt="Standard Otter icon">

Run a command with text on standard input. Edit the input to run it again. Standard output and standard error appear beside the editor.

## Build and run

Standard Otter is a native macOS app. It requires macOS 26 or later and Xcode 26 or later. Builds require a Git checkout.

```sh
make run
```

`make build` builds the app. `make test` runs the tests.

`make release` creates a signed, notarized disk image containing the app. It requires a Developer ID Application certificate and a `notarytool` keychain profile. The image name includes the Git revision and ends in `(dirty).dmg` when the working tree has changes.

## Usage

Select lines and use Editor → Shift Right (Command-]) to indent them. Tab inserts a literal tab and replaces selected text.

Enter a command and its arguments at the bottom of the window. A blank command uses `cat`. Quoted arguments and backslash escapes are supported. The command is launched directly. Pipes, redirects, shell expansion, aliases, and shell functions are not interpreted.

The command runs 700 milliseconds after an input edit. Editing the command alone does not start a run. Use the Run button to run the current command immediately. Each run has a five-second timeout. A run stops if standard output or standard error exceeds 8 MiB. Open run options to choose whether a new run stops earlier runs. By default earlier runs finish silently. Only the newest run updates the output.

Commands run in your home directory by default. Set a working directory in the run options for each window. Relative paths are resolved from your home directory. Changing the directory alone does not start a run.

At startup, the app loads the environment from your configured login shell. Windows open while it loads. Runs wait until loading finishes. If the shell fails or times out, the app uses its inherited environment and shows a warning.

Open windows, input, command, output, window positions, and run options are restored on launch. Restoring a window does not run its command. Closing a window or quitting the app stops its running commands. Once a command and its output finish, any remaining processes in its group are stopped. Commands run with the user's permissions. Cleanup is best effort, especially after a crash or force quit.

The editor uses [CodeEditorView](https://github.com/mchakravarty/CodeEditorView).
