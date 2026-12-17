# Synth for macOS

Synth for macOS is a native SwiftUI client for the
[Synth engine](https://github.com/synth-sh/synth). It communicates with a
bundled `synth acp` subprocess. See the [wire contract](docs/acp.md).

## Build and run

The app supports Apple Silicon Macs running macOS 26 or later. Install and
select Xcode 26 or later. The build also needs XcodeGen and Zig 0.17.1. On Apple
Silicon, `nix develop` provides Zig, XcodeGen, and SwiftLint.

From the repository root:

```sh
Scripts/build-app.sh
```

The script initializes the `engine` Git submodule at the pinned commit, builds
it, and embeds it in the app. The first build needs network access for the engine
and Swift packages. To skip the submodule and use a compatible engine you built
yourself, set `SYNTH_ENGINE` to its absolute path.

Open `DerivedData/Build/Products/Release/Synth.app` in Finder. The app uses
the same provider configuration and credentials as the terminal client.
Manage provider credentials and MCP servers under **Settings > Models & MCP**.

To build in Xcode, run `xcodegen` before opening `Synth.xcodeproj`. A
successful run of the build script supplies the default engine at
`DerivedData/engine/bin/synth`. You can also set the `SYNTH_ENGINE` build
setting to another compatible engine. Xcode picks up new Swift files in
`App/` automatically. Rerun XcodeGen after changing `project.yml`.

The desktop version is set in `project.yml`. To adopt a new engine version,
initialize the submodule if needed, then check out the desired tag or commit
and stage the new pin before building:

```sh
git submodule update --init -- engine
git -C engine fetch --tags
git -C engine checkout --detach <tag-or-commit>
git add engine
Scripts/build-app.sh
```

Commit the updated `engine` pin after verifying the build.
See [Releasing Synth Desktop](docs/releasing.md) for distribution.

## Using the app

Choose **New Conversation** to chat without a project. Standalone chats use
`~/Library/Application Support/Synth/Conversations` as their working
directory. To work in a folder, choose **Open Project** or use the plus
button next to an existing project.

The sidebar shows when a background conversation is running or needs input.
Select **More Conversations** to load older chats. Press **Return** to send or
steer, **Shift–Return** for a new line, or **Stop** to cancel the current turn.

The composer renders Markdown as you type and reveals the syntax around your
caret. Use **Format** or the usual Bold, Italic, and Link shortcuts. Type `/`
at the start of a draft to discover actions and skills, or type `@` to select a
project file and include its contents. Use the arrow keys to move through
suggestions and **Tab** or **Return** to choose one.

Paste, drop, or choose images and text files using **Attach Files**. Long
pastes appear as removable text attachments that you can preview or insert back
into your draft. The composer keeps each conversation's draft and attachments
separate. Conversation messages use the same Markdown styles as the composer.
Select a linked file in a sent message to see the contents that went to the agent.

Use **Show Workspace** in the toolbar to open Git Changes beside the
conversation. Use **Add Tab** to open a Git Changes, Terminal, or Browser tab.
**Show Bottom Pane** opens a terminal below the top tabs. Both panes have
their own tabs, and you can drag the divider between them to resize them.
New terminals start in the current checkout or conversation directory.
Hiding the workspace or the bottom pane keeps its terminals running.

Each conversation has its own temporary WebKit browser. Synth locks the page
while working and unlocks it when the turn ends. Choose **Take Control** to
interrupt a browser action or enter private information. Synth cannot read or
operate the tab again until you choose **Allow Synth**. Tell Synth when you
are ready to continue.

Use **Browser Options > Developer Tools** to open Web Inspector in its own
window. Ask Synth to check network requests with `browser_network`. It reads
up to 40 recent resource timings for the current page. Synth observes fetch
and XHR calls to supplement WebKit’s timing data with methods and statuses.
The log omits query strings, fragments, headers and bodies. Paths can still
contain sensitive information. Missing or cross-origin requests may have
limited details.

The viewport
presets change the page dimensions without emulating a different device.
Closing the tab clears its browsing data. To disable the browser and its
tools, turn it off in **Settings > Browser** and restart Synth.

Choose **Synth > Settings > Appearance** to browse the bundled themes.
Selecting a theme updates the conversation window immediately and saves your
choice for the next launch. Enable **Match terminal background to app theme**
to apply the theme's background to open and new terminals. Terminals use their
default background until you enable it.

Use **Synth > Settings > Models & MCP** (⌘,) to connect providers and manage
MCP servers. Use the plus button next to model search to save an unlisted
model ID for a supported provider. Saved IDs appear in the conversation's
model picker alongside the provider catalog. Click a model in the
conversation picker to switch to it. Saving another provider in Settings
makes its models available in the picker.

The **MCP Servers** tab has forms for standard I/O and HTTP servers. Use the
JSON button in the editor for direct configuration. The list shows each
server's connection status in the current conversation. Use **Restart Engine**
to reload definitions for open conversations without quitting Desktop. Finish
active turns before restarting.
The connection switch applies immediately to a loaded server. To enable a
server disabled in its definition, edit the definition and restart the engine.
Conversations shared with another client reload their configuration when their
host restarts.

Open **Synth > Settings > Notifications** to control alerts for input
requests and turn outcomes, and choose where sounds play. Select
**Enable macOS Notifications** to get alerts when the conversation window
is inactive. While you view another chat, alerts appear in the top-right
of the window. A dot in the sidebar marks a chat with unseen activity.

## Development

```sh
swiftlint lint --strict
swift test
python3 Tests/Fixtures/fake_provider.py DerivedData/Build/Products/Release/Synth.app/Contents/Helpers/synth
```

The integration test starts a provider on a loopback port with temporary
projects and its own database, config, and socket directory. It exercises
approvals, questions, steering, cancellation, reload, and multi-session
routing. Plain `swift test` skips the engine integration scenario.

After an intentional wire contract change, regenerate the fixture from
the matching engine checkout:

```sh
(cd /path/to/synth && zig build acp-fixtures) > Tests/SynthClientTests/Fixtures/stream.jsonl
```
