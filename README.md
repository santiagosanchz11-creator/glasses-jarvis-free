# Gafas: a hands-free voice assistant for Meta smart glasses

Gafas ("glasses" in Spanish) is an iPhone app that turns Meta smart glasses into a talking assistant. It listens through the glasses' microphone, sees through their camera, and answers through their speakers. The assistant is called **"Jarvis"** and runs on Google's **Gemini API free tier**, so day-to-day use costs nothing.

The iPhone talks to Gemini directly over the internet. You only need a Mac to build and install the app. The interface and the assistant speak Spanish.

## What it can do

- **Answer questions:** "Jarvis, how many grams are in a pound?"
- **See what you see:** "Jarvis, what does that sign say?" It takes a photo with the glasses' camera and describes it.
- **Reminders and calendar:** "Jarvis, remind me tomorrow at 9 to call the bank." It can also create events and read your agenda.
- **Hand off long tasks (optional):** "Jarvis, research three hotels in Oaxaca and write me a document." This starts a Claude Code session in the cloud; the result shows up in the Claude app.

After each answer you have 12 seconds to keep talking without saying "Jarvis" again.

### Limitations

- **No web search:** Google Search grounding isn't available on the Gemini free tier, so the assistant says when it doesn't have up-to-date information instead of guessing.
- **Daily limits:** the free tier caps the number of requests per day. The app uses `gemini-3.5-flash-lite`, which typically answers in under a second, and switches to `gemini-3.1-flash-lite` if the first model is overloaded or its quota runs out.
- **Camera over Bluetooth:** with a free Apple developer account, the Wi-Fi entitlements the Meta SDK prefers for photos aren't available, so photos rely on Bluetooth. Voice works either way.

## How it works

```
Glasses mic ──Bluetooth HFP──▶ iPhone speech recognition ──▶ wake word "Jarvis"
                                                                 │
Glasses speakers ◀── iPhone text-to-speech ◀── Gemini API (streaming) ◀─┘
                                                  │
                                    tools: take_photo (Meta Wearables SDK),
                                    reminders, calendar, delegate_task
```

- Speech is transcribed on the iPhone with Apple's Speech framework (on-device when the language supports it).
- Answers are streamed from Gemini and spoken sentence by sentence, so the assistant starts talking before the full reply has arrived.
- Gemini calls the app's tools through function calling; photos go back to the model inside the function response.

## Requirements

- A Mac with Xcode 26.4 or later, and an iPhone with iOS 17.2 or later
- Meta smart glasses paired in the Meta AI app
- A free Gemini API key from [Google AI Studio](https://aistudio.google.com/apikey). Don't add a billing account if you want to make sure you're never charged.

## Install

1. **Glasses developer mode:** in the Meta AI app, go to Settings > your glasses > Developer mode. It can switch itself off after a glasses firmware update.
2. **Open the project:** open `Gafas.xcodeproj` in Xcode. The first time, Xcode downloads the [Meta Wearables Device Access Toolkit](https://github.com/meta/meta-wearables-dat-ios) (version 1.2.0).
3. **Signing:** select the Gafas target > Signing & Capabilities, choose your team, and change the bundle identifier (`com.omarsantiago.gafas`) to one of your own.
4. **Run:** connect your iPhone, select it as the destination, and press Run. If iOS asks, turn on Developer Mode on the iPhone under Settings > Privacy & Security. With a free Apple account, also trust the developer certificate under Settings > General > VPN & Device Management.
5. **Set up the app:** in the app's Settings, save your Gemini API key, tap "Conectar gafas" (connect glasses), then "Permitir la cámara" (allow camera).

With a free Apple account the installation expires after 7 days and you need to run it again from Xcode.

### Choosing a voice

In the app's Settings > Voz you can pick any Spanish voice installed on the iPhone and preview it. For a much more natural sound, first download an "Enhanced" or "Premium" Spanish voice under iPhone Settings > Accessibility > Spoken Content > Voices.

## Handing off tasks to Claude Code (optional)

1. At [claude.ai/code/routines](https://claude.ai/code/routines), create a routine with an **API** trigger and choose the repositories and connectors it can use.
2. Give it instructions like these. Without them, Claude treats the request as information rather than a task:

   > Do the task in the routine-fire-payload block. I dictated it by voice from my glasses, so it may contain transcription errors. Don't message other people, don't buy anything, and don't delete anything: prepare it for me to confirm.

3. Copy the **Fire URL** and the **Token** into the app's Settings.

These tasks use your Claude plan, not Gemini. The feature is in preview and may change.

## Privacy

- Speech is transcribed on the iPhone when the language allows it; otherwise Apple transcribes it on its servers.
- Sentences addressed to the assistant, photos, and calendar events it looks up are sent to the Gemini API. **On the free tier, Google may use this content to improve its products**, so don't show it anything private.
- API keys are stored in the iPhone's Keychain, never in the code. This setup is meant for personal use: shipping the app to others would require a server to hold the keys.
- Meta SDK analytics are turned off.

## Code layout

- `GafasCore/`: the conversation with Gemini, tool definitions, streaming parser, sentence chunking and wake-word detection. It has no iOS dependencies and has tests: `cd GafasCore && swift test`.
- `App/`: audio, glasses, calendar, voice and the SwiftUI interface.
- `Config/`: Info.plist and entitlements.

## License

[MIT](LICENSE)
