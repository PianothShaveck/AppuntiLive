# AppuntiLive

AppuntiLive is a minimal, native macOS app for real-time speech transcription and structured AI meeting notes. It transcribes your microphone, a call, or an imported media file locally on Apple Silicon, identifies speakers with persistent acoustic voiceprints, and optionally summarizes topics as the conversation unfolds.

## Features

- **On-device transcription.** Nvidia Parakeet TDT v3 runs through FluidAudio and Core ML. Whisper Large v3 Turbo runs through WhisperKit and supports a wider range of languages. An existing MacWhisper CLI installation is also supported as an optional engine.
- **Speaker recognition.** On-device diarization uses acoustic voiceprints to match returning speakers. Rename a speaker from the transcript or the toolbar’s Speakers popover. Speaker names and voiceprints are saved with the session and restored on relaunch.
- **Incremental AI notes.** AppuntiLive sends new transcript text and relevant existing notes to your selected provider to update topics as the conversation progresses. Refresh the summary on demand or select a 30-, 60-, or 90-second automatic interval.
- **Audio and video import.** Open or drag in a file such as `.m4a`, `.mp3`, `.wav`, `.mp4`, or `.mov`. Export the session as Markdown.
- **Crash recovery.** AppuntiLive saves session text and metadata locally, restores your current session on relaunch, and keeps up to 30 archived sessions accessible from the overflow menu.
- **Seven interface languages.** Change the interface language in Settings while AppuntiLive is open. Audio language is a separate setting.
- **Built-in downloads and updates.** Install local models from **Models & Dependencies…** and check for app updates through GitHub Releases.

## Requirements

- Apple Silicon Mac with **macOS 14 (Sonoma)** or later.
- Microphone permission when macOS prompts for it.
- Internet access for the initial model downloads, optional online summaries, and update checks. Transcription runs locally once the selected model is installed.
- Free space for the models. Allow about **480 MB** for Parakeet v3, **630 MB** for Whisper Large v3 Turbo, and **60 MB** for speaker voiceprints. Downloads and caches can require additional space.

## Installation & 2-Minute Setup

The initial choices take about two minutes. Model download time depends on your connection.

1. Download the latest `AppuntiLive-*-macOS-arm64.zip` from [GitHub Releases](https://github.com/PianothShaveck/AppuntiLive/releases), unzip it, and move `AppuntiLive.app` to **Applications**. *(Release builds are ad-hoc signed: if macOS Gatekeeper warns on first launch, right-click the app and choose **Open**.)* You can also [build from source](#building-from-source--publishing-releases).
2. Open **Models & dependencies…** from the **Session** menu or the **⋯** menu. For any of the 25 European languages, choose **Parakeet v3**. For languages such as Chinese, Japanese, Korean, or Arabic, choose **Whisper Large v3 Turbo**. Select an audio language or use **Detect automatically**, then click **Install**. Install **Speaker recognition (Voiceprint)** if you want speaker identification.
3. Choose one of the summary options below, or select **Transcription only** in the setup sheet.
4. Choose your input in the toolbar and press **⌘↩** to start. Press it again to stop. Use **⌘2** to view the transcript or **⌘1** to view notes.

### Choose a summary provider

| Option | Setup |
| --- | --- |
| **Google Gemini API** | Open [Google AI Studio](https://aistudio.google.com/apikey), sign in, and create a Gemini API key. Select **Google Gemini API** in setup or **Settings → Summary**. Paste the key and click **Save**. The default model is `gemini-3.5-flash-lite`. |
| **Codex CLI (ChatGPT)** | Select **Codex CLI (ChatGPT)** and click **Install Codex**. The installer uses Homebrew or npm if available. Click **Sign in with ChatGPT**, complete the browser sign-in, and click **Re-check** when you return. The default model is `gpt-6-luna` (fast); you can switch to `gpt-6.2-sol` in **Settings → Summary**. |
| **OpenAI / Compatible API** | Select **OpenAI / Compatible API** in **Settings → Summary**. Create a key in your provider’s dashboard, paste it into AppuntiLive, and click **Save**. Enter the model your provider supports. The defaults are `gpt-6-luna` and `https://api.openai.com/v1`. For another provider, enter its OpenAI-compatible base URL. |
| **Transcription only** | Choose **Transcription only** during setup and leave any summary provider unconfigured. Once your speech model is ready, you can record or import audio and export the transcript without an account or API key. |

If Codex is already installed, you can use the copy AppuntiLive detects. If you prefer to sign in from Terminal, run `codex login` and choose **Re-check** in AppuntiLive when finished.

## Recording Calls With BlackHole 2ch

AppuntiLive records the selected input device. BlackHole 2ch makes call output available as an input, and macOS Audio MIDI Setup can combine it with your microphone.

1. Open **Models & Dependencies…** and click **Install** next to **BlackHole 2ch**. The built-in installer uses Homebrew. You can also use the [BlackHole installer](https://existential.audio/blackhole/). Use **Re-check** and refresh the input menu after installing. Restart macOS if the driver requires it.
2. In **Audio MIDI Setup**, create a **Multi-Output Device** with your headphones and **BlackHole 2ch**. Use it as the call’s speaker output where the call app allows device selection, or choose it under **System Settings → Sound → Output**. This sends remote voices to your headphones and BlackHole. [BlackHole Multi-Output Device guide](https://github.com/ExistentialAudio/BlackHole/wiki/Getting-Started:-Creating-a-Multi-Output-Device)
3. To capture both sides of the call, create an **Aggregate Device** in Audio MIDI Setup containing your microphone and **BlackHole 2ch**. Use a common sample rate, where available, and enable drift correction for devices other than the clock source. Select this Aggregate Device as the input in AppuntiLive. Keep your physical microphone selected in the call app so other participants hear you. [Apple’s Aggregate Device guide](https://support.apple.com/en-us/102171)
4. If you only need system or remote audio, select **BlackHole 2ch** directly in AppuntiLive. For microphone-only transcription, select the microphone directly.
5. Check that the input meter responds to each source before the call. Restore your usual output in macOS when you finish.

Obtain any consent required before capturing or transcribing a call.

## Privacy & Audio Storage

**Audio saving is off by default.** The built-in Parakeet and Whisper engines keep live capture in memory. AppuntiLive writes no recording file unless you enable **Save audio** before recording. Imported files are read from their original locations. Enabling **Save audio** writes an AAC `.m4a` file under `~/Library/Application Support/AppuntiLive/Recordings/`. Use **⋯ → Reveal audio in Finder** or **Delete audio file** for the session’s saved recording. The optional MacWhisper CLI uses temporary WAV files while it transcribes live audio.

AppuntiLive stores current and archived session data locally under `~/Library/Application Support/AppuntiLive/`. Session data includes transcript text, notes, speaker names, and acoustic voiceprint data when speaker recognition is used. Google Gemini and OpenAI-compatible API keys are stored in the macOS **Keychain**. Codex sign-in is managed by Codex CLI.

Local speech recognition does not send audio to the summary provider. When you use an online summary provider, it receives transcript text, speaker labels, and relevant note context for the update. Leave summaries unconfigured to keep transcription local.

## Supported Languages

| Feature | Languages |
| --- | --- |
| **Interface** | Italiano, English, Español, Français, Deutsch, 简体中文, 日本語. You can also follow the macOS system language. |
| **Parakeet v3** | Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Greek, Hungarian, Italian, Latvian, Lithuanian, Maltese, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Spanish, Swedish, and Ukrainian. |
| **Whisper Large v3 Turbo** | 99+ languages via WhisperKit, including Chinese, Japanese, Korean, Arabic, Hindi, Vietnamese, and Thai. |

Choose the interface language in **Settings → General**. Select a speech engine and audio language in **Settings → Models** or the **⋯** menu. In **Settings → Models**, you can also pick any installed model when using **MacWhisper CLI**, or choose an existing local model folder (such as a WhisperKit or FluidAudio cache) to reuse already-downloaded files without duplicating disk space.

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| **⌘↩** | Start or stop live transcription |
| **⌘1** | Show Summary |
| **⌘2** | Show Transcript |
| **⌘O** | Import an audio or video file |
| **⌘R** | Update the summary |
| **⌘S** | Export the session as Markdown |
| **⌘K** | Start a new session and archive the current one |
| **⌘,** | Open Settings |

Open **⋯ → Saved sessions** to restore an archived session. During transcription, click a speaker badge or the toolbar’s Speakers button to assign a name.

## Building From Source & Publishing Releases

Build on an Apple Silicon Mac with Swift 6.2 or newer and the Xcode command-line tools.

```bash
git clone https://github.com/PianothShaveck/AppuntiLive.git
cd AppuntiLive
swift test
./scripts/build_app.sh
```

The build script creates an ad-hoc-signed `AppuntiLive.app` in the repository root. Set `APP_VERSION` to override the bundle version, or `CODESIGN_IDENTITY` to use your own signing identity.

To publish a release, add an entry such as `## [1.0.0]` to [CHANGELOG.md](CHANGELOG.md) and push a matching `v<version>` tag. The [release workflow](.github/workflows/release.yml) runs the tests, builds the arm64 bundle, and publishes a ZIP and SHA-256 checksum. It reads release notes from the matching changelog section and enables GitHub’s automatically generated notes. The in-app updater reads the latest release through the GitHub API and offers **Update & Restart** when a ZIP is available.

## License

Released under the [MIT License](LICENSE).

## Note rapide in italiano

Scarica [AppuntiLive dalle release](https://github.com/PianothShaveck/AppuntiLive/releases) e apri **Modelli e dipendenze…**. Installa **Parakeet v3** per l’italiano oppure **Whisper Large v3 Turbo** per una scelta più ampia di lingue. Se vuoi i riassunti, configura Gemini, accedi a Codex con ChatGPT o aggiungi una chiave per un’API compatibile. Puoi anche scegliere **Solo trascrizione**. Premi **⌘↩** per avviare o fermare la trascrizione. **Salva audio** è disattivato di default.
