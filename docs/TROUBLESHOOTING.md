# When something does not work

Every problem with the connection is named in the app, with the cure: in the settings, press **Change** next
to the connection. For a server of your own there is a table of errors in
[litellm/README.md](../litellm/README.md#when-something-does-not-work).

## Both

**"Google's quota is used up."** The free tier has limits per minute and per day. Wait, or switch on
billing in [Google AI Studio](https://aistudio.google.com). The recording is kept meanwhile.

**The microphone delivers silence.** It is muted, by a switch on the headset or in the sound settings, or
the wrong one is selected in the app's settings.

**The start of a sentence is missing with Bluetooth headphones.** They need up to a second to switch their
microphone on. "Automatic" therefore prefers the built-in one.

**Gemini did what I said instead of writing it down.** Switch off "Remove filler words" in the settings.
More about this in [ARCHITECTURE.md](ARCHITECTURE.md#when-something-goes-wrong).

**A name is always wrong.** Add it to "Your words" in the settings, but keep that list short: Gemini may
also use a listed word where a similar one was meant.

## Mac

**Nothing happens when I hold the key.**
- Accessibility is missing: System Settings > Privacy & Security > Accessibility.
- It was switched on before an update. macOS ties the permission to the exact build, so switch it on again.
  If it looks switched on and still does not count, remove OpenWhisper with the minus button and add it
  again. With a build signed by a certificate (`tools/make-signing-cert.sh`) this happens only once.
- A password field has the keyboard, or Terminal's Secure Keyboard Entry is on. macOS then hides all keys
  from other apps. Clicking the bar still works.

**The text appears, but is not inserted.** It is on the clipboard: press Command-V. The app may listen to
keys but not press any. Remove and add it under Accessibility as above.

**Fn opens the emoji picker.** System Settings > Keyboard > "Press Globe key to" > "Do Nothing".

**A server in the home network is not found.** Allow OpenWhisper under System Settings >
Privacy & Security > Local Network.

## Windows

**"Windows protected your PC."** The app is not signed with a paid certificate. Click **More info**, then
**Run anyway**.

**Nothing happens when I hold the key.**
- The app in front runs as administrator. Windows hides its keys from normal apps and does not let them
  insert anything there. The bar still works, and the text waits on the clipboard.
- The keyboard has no right Ctrl key. Choose another one in the settings.

**The microphone is not allowed.** Settings > Privacy & security > Microphone: switch on "Microphone access"
and "Let desktop apps access your microphone".

**Uninstall.** Settings > Apps > Installed apps > OpenWhisper.

## Reporting a bug

Settings > Copy diagnostics contains versions, permissions and times, but no text, key or address.
