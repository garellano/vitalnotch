# Security

VitalNotch can answer Claude Code's permission requests, so a bug here can matter. Thank you for looking.

## Report a problem

Please do not open a public issue. Use
[**Report a vulnerability**](https://github.com/garellano/vitalnotch/security/advisories/new) instead. Only you and the
maintainer can read it.

Say what happens, how to repeat it, and your versions of macOS, VitalNotch and Claude Code. This is a side project of one
person, so an answer may take a few days.

## What matters most

- The panel shows something other than what "Allow once" approves.
- A request is approved without a click on its button.
- Another user, or a program that should not, talks to the app through its socket.
- Commands or prompts end up in a file, in a log or on the network.
- Connecting or disconnecting damages the settings of Claude Code.

## Versions

Only the latest release gets fixes.
