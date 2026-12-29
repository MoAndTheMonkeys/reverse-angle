# Security and privacy

Reverse Angle can record a person's face, voice and movement. Ask first, record only what they agreed to, and delete it when you said you would.

## Where things are kept

- **On the screening device:** each session has its own folder under `Application Support/Reverse Angle` in the app's data. Recordings are not encrypted by the app beyond what the device does, so use a device you control, with a passcode and disk encryption on. With eye tracking on, an iPad session also keeps the position and angle of the head and of each eye, about 30 times a second, and where the film was on the screen. These stay on the device: they are in no package and no export.
- **In the studio:** accepted results are in `Application Support/Reverse Angle/Studio` on that Mac.
- **Keys:** each device's private keys are in its keychain. They never leave it.

## What crosses between devices

The app sends results to the studio only when the viewer chose "Send to the studio". A package holds:

- timed measurements, and whether the film was completed
- the codes for the study, cut, site and participant
- the session's ID, date, film length and deletion date
- a hash of the film file and, when available, a fingerprint of its sound
- outside the encryption: the session ID, a hash of the study code, the IDs of the sending and receiving devices, a digest of the package, the format and its version, a one-time key and the signature

The study, cut, site and participant codes travel as hashes. Someone who guesses a name can check the guess, so use codes nobody can guess.

The app never sends video, voice, private notes or the film. The package is encrypted for the paired studio and signed by the sender. The two operators compare a short code by phone or in person before the first delivery, so a swapped key is noticed. The app writes the package to a folder you choose. Whoever runs that folder can see that a file exists, its size and its date.

**Exports by hand are separate.** The person running the screening can export any saved session's measurements as a JSON file, and its moments and notes as a CSV file, a plain text list or marker files for editing apps, also when the viewer did not choose sending. The choices screen says so before the film. Those files are not encrypted.

## The network

The app has no server, no account, no usage tracking and no update check. It goes online only when an operator opens a Frame.io link inside it, on the iPad.

## What it does not protect against

- Someone who can unlock the device can open the operator tools.
- Withdrawing a session removes it from the studio. It cannot remove copies you saved elsewhere, such as reports, exports and backups.

## Report a problem

Use **Report a vulnerability** on this repository's Security tab. Please do not open a public issue for it, and never attach a real viewer's session.
