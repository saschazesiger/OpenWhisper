<p align="center">
  <img src="assets/wordmark.svg" alt="OpenWhisper" width="700">
</p>

<p align="center">
  <a href="https://github.com/saschazesiger/OpenWhisper/actions/workflows/build.yml"><img alt="Build" src="https://github.com/saschazesiger/OpenWhisper/actions/workflows/build.yml/badge.svg"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-111?logo=apple">
  <img alt="MIT" src="https://img.shields.io/badge/license-MIT-111">
</p>

**Speak. It's written.** Hold a key, talk, let go. Your words appear live in a card above a small
bar at the bottom of the screen, and land cleaned up at your cursor, in every app.

<p align="center">
  <a href="https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.dmg"><img alt="Download for Mac" src="https://img.shields.io/badge/Download_for_Mac-OpenWhisper.dmg-7b61f0?style=for-the-badge&logo=apple&logoColor=white" height="40"></a>
</p>

<p align="center">
  <img alt="The bar with the voice, and above it the card with the live text" src="docs/screenshots/stage-listening.png" width="760">
</p>

- **Live.** The text appears while you speak, not afterwards.
- **Clean.** No "um", no false starts, with punctuation and lists. Or word for word, if you prefer.
- **Your own server.** Speech goes through your [LiteLLM](https://docs.litellm.ai) to Google's
  `gemini-transcribe-live-1`. The Google key never leaves the server.
- **Nothing gets lost.** If the connection breaks, the recording continues and is sent again. If the
  server is gone for good, the recording waits on your Mac.
- **Small.** Native Swift, no dependencies. The app speaks English and German.

## What you need

1. A Mac with macOS 13 or newer.
2. A Gemini API key from [Google AI Studio](https://aistudio.google.com/apikey). There is a limited
   free tier; paid, an hour of dictation costs about 0.40 dollars.
3. LiteLLM Proxy 1.81 or newer with the small extension from [`litellm/`](litellm/README.md).

The app explains all of this step by step, hands you the extension, checks every station of the
connection, and says what to do when one of them fails. No server yet? It writes a complete one for
Docker into a folder; starting it is one command.

<p align="center">
  <img alt="The connection page with the check" src="docs/screenshots/connection.png" width="820">
</p>

## Install

1. [Download OpenWhisper.dmg](https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.dmg)
   and drag OpenWhisper onto Applications.
2. Open it. The app is not signed with a paid Apple certificate, so macOS warns once: click **Done**, open
   **System Settings > Privacy & Security**, scroll down and press **Open Anyway**.

Or paste this into Terminal. It installs and starts the app without that warning, and later updates it:

```bash
curl -fsSL https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.sh | bash
```

From there the app leads you through the rest. macOS asks for two permissions: the microphone, and Accessibility, which lets the app see your key
in other apps and insert the text there. After an update, switch Accessibility on again.

<details><summary>Build it yourself</summary>

This needs only the command line tools (`xcode-select --install`):

```bash
git clone https://github.com/saschazesiger/OpenWhisper.git && cd OpenWhisper && ./build.sh
```

</details>

## Use

| | |
|---|---|
| **Hold** the right Command key | Speak, let go, the text is inserted. |
| **Tap it twice** | Both hands free. Tap once more to finish. |
| **Escape** | Discards the dictation. |
| **Click the bar** | The same with the mouse. A right click shows the language and other choices. |

Any other modifier, Fn or a key combination works too: Settings > Key.

## Privacy

Speech travels from your Mac to your server and on to Google. The extension logs and stores neither
speech nor text. On the Mac the app keeps the text history, which you can switch off, and a recording
only as long as it could not be sent. There is no telemetry. On Google's free tier, Google may use the
data to improve its products. Details: [docs/PRIVACY.md](docs/PRIVACY.md).

## More

- [The LiteLLM extension](litellm/README.md): installing it, reverse proxies, errors
- [When something does not work](docs/TROUBLESHOOTING.md)
- [How the app is built](docs/ARCHITECTURE.md), and [how the key works](docs/HOTKEY.md)

```bash
./tests/run-tests.sh     # logic, and on a Mac everything that needs AppKit
./tests/network.sh       # the app's network code against a real LiteLLM, with faults
python litellm/test_relay.py
./tools/make-shots.sh    # the pictures on this page
```

GitHub runs all of them for every change, plus [`tests/e2e.sh`](tests/e2e.sh): a computer voice
speaks into the finished app, and the sentence has to arrive in a text field. Google is played by a
stand-in there.

MIT, see [LICENSE](LICENSE). Not affiliated with OpenAI, Google, LiteLLM or Apple.
