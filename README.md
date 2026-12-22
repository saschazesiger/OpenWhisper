<p align="center"><img src="assets/logo.svg" alt="" width="84"></p>
<h1 align="center">OpenWhisper</h1>
<p align="center">Hold a key, speak, let go. The text is at your cursor, in every app.</p>

<p align="center">
  <a href="https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.dmg"><img src="assets/download-mac.svg" alt="Download for Mac" height="60"></a>
  &nbsp;
  <a href="https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.exe"><img src="assets/download-windows.svg" alt="Download for Windows" height="60"></a>
</p>

<p align="center">
  <img alt="The live text above the bar while somebody speaks" src="docs/screenshots/stage-listening.png" width="640">
</p>

The text appears while you speak. When you let go, it is cleaned up: no "um", no false starts, with
punctuation. If the connection breaks, the recording is kept and sent again. Both apps are native, small
and speak English and German.

## Set up

1. **Install.**

   | Mac | Windows |
   |---|---|
   | Open [OpenWhisper.dmg](https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.dmg) and drag the app onto Applications. | Open [OpenWhisper.exe](https://github.com/saschazesiger/OpenWhisper/releases/latest/download/OpenWhisper.exe). It installs itself, without administrator rights. |
   | The first time, macOS warns. Click **Done**, then **System Settings > Privacy & Security > Open Anyway**. | The first time, Windows warns. Click **More info**, then **Run anyway**. |

2. **Paste a key.** The app opens the page where Google gives you a free one, and checks it as soon as
   you paste it. On a Mac it then asks for two permissions and shows where to switch them on.
3. **Speak.** Hold **right Command** on a Mac or **right Ctrl** on Windows.

The warnings appear because the apps are not signed with a paid certificate. One command installs or
updates without them:

```bash
# Mac, in Terminal
curl -fsSL https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.sh | bash
```

```powershell
# Windows, in PowerShell
irm https://raw.githubusercontent.com/saschazesiger/OpenWhisper/main/install.ps1 | iex
```

## Use

| | |
|---|---|
| **Hold** the key | Speak, let go, the text is inserted. |
| **Tap it twice** | Both hands free. Tap once more to finish. |
| **Escape** | Discards the dictation. |
| **Click the bar** | The same with the mouse. |

Another key, the language and your own words are in the settings.

## Cost and privacy

Google's free tier has a daily limit. Paid, an hour of dictation costs about 0.40 dollars.

Your voice goes straight to Google's `gemini-transcribe-live-1`, and nowhere else. There is no account and
no telemetry. On the free tier Google may use dictations to improve its products, on the paid tier not.
More in [docs/PRIVACY.md](docs/PRIVACY.md).

**For teams, or to keep the Google key off your computer:** run it through your own
[LiteLLM](https://docs.litellm.ai) server. In the setup choose "Use my own LiteLLM server";
[litellm/README.md](litellm/README.md) has the rest.

## More

[When something does not work](docs/TROUBLESHOOTING.md) ·
[How it is built](docs/ARCHITECTURE.md) ·
[How the key works](docs/HOTKEY.md)

<details><summary>Build it yourself</summary>

On a Mac, with the command line tools (`xcode-select --install`):

```bash
git clone https://github.com/saschazesiger/OpenWhisper.git && cd OpenWhisper && ./build.sh
```

On Windows, with the [.NET SDK](https://dotnet.microsoft.com/download):

```powershell
git clone https://github.com/saschazesiger/OpenWhisper.git; cd OpenWhisper; powershell -ExecutionPolicy Bypass -File windows\build.ps1 -Run
```

</details>

MIT, see [LICENSE](LICENSE). Not affiliated with OpenAI, Google, LiteLLM, Apple or Microsoft.
