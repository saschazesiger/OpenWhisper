# When something does not work

Start with **Connection > Check connection**. It walks from the Mac to Google and names the first
station that fails, with the cure. The table of server errors is in
[litellm/README.md](../litellm/README.md#when-something-does-not-work).

## Nothing happens when I hold the key

- **Accessibility is missing.** System Settings > Privacy & Security > Accessibility.
- **It was switched on before an update.** macOS ties the permission to the exact build. The new version
  removes the old entry when it starts, so switch it on again. If it looks switched on and still does not
  count, select OpenWhisper, remove it with the minus button and add it again.
  With a build signed by a certificate (`tools/make-signing-cert.sh`) this happens only once.
- **The key is paused.** See the menu bar icon.
- **A password field has the keyboard**, or Terminal's Secure Keyboard Entry is on. macOS then hides
  all keys from other apps. Clicking the bar still works.

## The text appears, but is not inserted

It is on the clipboard: press Command-V. The app may listen to keys but not press any. Remove and add
it under Accessibility as above.

## Fn opens the emoji picker

System Settings > Keyboard > "Press Globe key to" > "Do Nothing".

## "The microphone delivers silence"

The microphone is muted, by a switch on the headset or in System Settings > Sound > Input.

## The start of a sentence is missing with Bluetooth headphones

They need up to a second to switch their microphone on. Choose the Mac's own microphone in the
settings. That is also what "Automatic" does.

## A server in the home network is not found

Allow OpenWhisper under System Settings > Privacy & Security > Local Network.

## Gemini did what I said instead of writing it down

Choose **Word for word** in the settings, or via a right click on the bar. More about this in
[ARCHITECTURE.md](ARCHITECTURE.md#when-something-goes-wrong).

## A name is always wrong

Add it to the dictionary, but keep that list short: Gemini may also use a listed word where a similar
one was meant.

## Reporting a bug

Help > Copy diagnostics contains versions, permissions and times, but no text, key or address.
