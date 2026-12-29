# Reverse Angle in detail

Reverse Angle has two sides. On the **screening device**, an iPad or a Mac, a viewer chooses what to share and watches the film. In the **studio**, on a Mac, the film team opens its own copy of the film and reviews the results on a timeline.

## What works today

The tests use invented viewers and generated picture and sound.

| Part | What the tests show | What nobody has shown yet |
|---|---|---|
| Studio | It finds planted reactions in an invented audience of 48, counts who is included, compares two cuts, suggests scenes and keeps notes | Results from a real audience |
| Shared moments | With no planted reaction, 4.4% to 6.5% of films show a false one | Real movement patterns |
| Two cuts | With no planted change, 3.6% to 6.8% of comparisons name a false one | Real audiences |
| Markers | Files for Resolve, Avid, Premiere and Final Cut read back on the right frame at every common rate | Import in the editing apps themselves |
| Long films | Two hours of generated picture and sound: 21 of 216,000 frames lost and no sound lost | A real camera and microphone for two hours |
| Recovery | A session killed during its save is recovered at the next launch | A power cut |
| Delivery | Pairing, encryption, expiry and withdrawal work between test devices | Two real sites |

## Eye tracking

Eye tracking is an experiment. It has not been validated on real people, and it must not be used to say what a viewer looked at.

A guest's eye positions count only when a check before the film and an optional 6-second check after it both pass, and at least 70% of the film was measured. If only up and down fails, the review shows left to right alone. In every other case the position is unknown in the replay, the exports and the studio. The checks can miss a drift in the middle of a film.

## What the app does not claim

- **Feelings.** A mouth movement can be a laugh, a word or a yawn. Watch the scene before you decide.
- **Attention.** A visible face does not show that someone was following. A look away does not show that they were bored.
- **Causes.** A difference between two audiences can come from the room, not the edit.
- **Every cut.** The studio can miss a cut into or out of a shot that shakes and flickers hard. In a one-off run it found 4 of 80 such invented cuts; that run is not in the tests. Split the scene by hand there.
- **Small groups.** For groups under five, the studio withholds movement results and scene figures. It still shows how many people and anonymous sessions were counted.

## What it records

Each of these is a separate choice, and a viewer can stop at any time: measurements of the face, head and eyes, video, room sound, local video analysis, and sharing results with the studio. With every choice off, no session is saved.

Results that reach the studio hold a session code, time ranges, movement flags and a fingerprint of the film. They never hold the film, the viewer's recordings or a path on the device. The full list is in [Security and privacy](../SECURITY.md#what-crosses-between-devices).

## Requirements

- **Studio:** an Apple silicon Mac with macOS 14 or later.
- **Screening device:** the same, or an iPad with iPadOS 17 or later. Eye tracking on the iPad needs a TrueDepth camera.
- **Film:** a local movie file. On the iPad, also a Frame.io share opened in the app.

## More

- [Run a screening and review it](operator.md)
- [The words the app uses](glossary.md)
- [How it got here](HISTORY.md)
- [Build, test and change it](../CONTRIBUTING.md)
