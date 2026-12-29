# Run a screening and review it

This is an early version. Rehearse with the bundled 24-second film before you invite anyone. The app has no hosted service: you supply the film, the devices and the shared folder.

**What to expect.** Before the lights, a gold head shows the guest how to sit, with the guest's own head drawn over it. Then the gold head moves in a circle and the guest copies it, in about 10 seconds. The lights start anyway after 25 seconds of finding the seat, or 22 seconds of circling. Each light plays a soft note. A guest can leave when the film ends. Guests whose opening check passed get a 6-second closing check. It starts by itself 12 seconds after the film, and they can skip it. Eye positions count only when both checks pass. When the closing check is skipped, the review still shows the measured positions, marked Not checked at the end, and the studio receives none of them. When a closing check fails, the positions stay hidden. When only up and down fails, the review shows left to right as a band on the picture, and the studio shows the part of the picture the audience shared. Update the studio before the screening devices: an older studio refuses results with eye positions. A healthy video recording cannot replace them. Diagnostic mode always runs the closing check.

## Prepare a screening

1. Choose Team on the first screen, then unlock Operator with the device owner’s credential. Use a device controlled by the study team. Someone who can unlock that device can also open the operator tools.
2. Choose a compatible local movie or the bundled 24-second rehearsal. On iPad, check the guest’s choices before opening an authorized Frame.io share. The page handles its own login. The app does not retain a second copy of the film.
3. Enter a study, cut and site code. Use an unpredictable study-specific participant code only if linking repeat visits is approved. Keep the field blank for anonymous sessions. Never use names or contact details.
4. Set the guest retention period in days. The diagnostic test is for your own trials. Its recordings stay until you delete them. Keep it off for guests.
5. Check available space and explain collection, recipients and deletion. Enable only the streams the viewer chooses. Local video analysis requires separate consent. Sharing requires authorized measurements and the three study codes.

## During and after playback

The calibration ring moves through the picture when eye tracking is enabled. A short hold gives the camera time to collect a usable reading. Ordinary movement does not pause a guest’s film. Tap the picture to reach playback controls. Stop recording ends capture while the film continues.

The viewer can leave at the end. No one has to save a file or answer questions. If the closing eye check is announced, Skip and finish ends the session. A viewer who has already left ends it too: the check stops when it finds no face for 6 seconds. If all capture options are off, no session is created. Otherwise the goodbye screen says the session is saved and shows its 8-character code. In Operator, expand Recording health on the session’s row for the verification, saved counts, gaps, missing streams and failures. Select the matching source again to replay it. Choose Observe only when the viewer opted into video analysis.

Use Save notes and wait for the verified message. You can export any saved session, also one whose guest did not choose "Send to the studio": that choice covers only sending. The choices screen tells guests so. Ask before you export, because the file holds their detailed measurements and notes. Never put them in the delivery folder. Deleting a local session does not erase exports or previously imported studio copies.

## Review one screening

Open the saved session from Operator. Select the matching movie first to enable playback. If you only have a Frame.io timestamp, use that time in the original share. You can still inspect the readings, select a moment, move the playhead and add a marker here.

- Select a movement in the list or tap its marker on the timeline. The detail chart compares each second with the median of the three seconds before the flag. The dashed line is the threshold used to flag a change. A value of 2× means twice that threshold. A dash means insufficient readings. None of these readings establish attention or emotion.
- With a matching movie, choose **Play excerpt** to hear and see the interval from three seconds before the marker to four seconds after it. A new seek cancels the excerpt. Viewer replay needs separately authorized, readable media.
- With eligible eye tracking enabled, the gold area marks the estimated position. It shows how far off the estimate often is, and is dashed when the position was not checked at the end. The word beside the time says left, middle or right. The horizontal plot samples the same estimate across the film. Higher dots mean farther right. Missing or outside positions leave gaps. Turning the overlay off restores the mouth-movement timeline. Measurement details show the quality checks.
- Choose **Mark here** at the playhead to add your own editorial marker. Add notes to any marker. **Save notes** checks the stored markers and text by reopening them. The original recording remains unchanged.
- **Export for the edit…** writes the moments and notes as markers for an editing app, a spreadsheet (CSV) or a plain text list. **Export report JSON…** contains detailed measurements. Keep all exports under the study's retention and access rules.

## Pair a screening device and a studio

1. On the screening device open Studio pairing. On the Mac use Open studio at the top of Operator, then Sender pairing. Save each public identity file and exchange those files through an approved route. Keep private keys on their devices.
2. Import the other device’s identity. Confirm the pairing code through a separate trusted channel. Cancel if the code differs.
3. Assign the sending study to the correct paired studio. On the studio, grant that sender access for the same study and choose an expiry. Recheck the assignment after a device is replaced.
4. Select the delivery folder on the screening device. Use a study-approved folder accessible to the studio. Package creation uses the viewer’s sharing choice. Waiting sessions retry while delivery is enabled. Reapprove the delivery folder after quitting the app. A check of the sealed copy proves placement in the folder only.
5. In Studio choose Import results. Check added, refused, conflicting and duplicate counts. Imports… in the Library section lists past imports with each refused file and its reason. Withdrawing a session removes its file name from that list. A receipt on the sending device does not prove the studio accepted the file. Revoke access or stop delivery when the operation ends.

## Review on a master

On the Mac, choose **Open studio** and unlock its separate window. **Explore a sample study** needs no unlocking: it opens an invented audience of 48 with its own film, and throws your notes away when you leave. Hiding the application locks the window and pauses playback.

Open the studio’s original movie. For a changed version, choose Match by sound. Inspect covered ranges, gaps, offsets and timecode disagreement, and confirm the mapping only where the evidence agrees. Check framing before enabling positions on a different master. A dub, silent section, repeat or changed crop can make a match unreliable.

**See who is counted.** The line under the film’s name says how many people and anonymous sessions are counted, out of every imported session. Who is counted lists the rest with a reason. Name each cut, study and site with the pencil beside it. A name is confirmed only when it matches the words typed on the screening device.

**Find the moments.** Moved together lists each stretch where more viewers changed mouth position, or turned their heads, than their own usual movement explains. Click a row to play it from 5 seconds before to 3 seconds after. With two or more moments, **Play all in a row** goes through them in the order of the film. Pause keeps your place. Stop, or a click anywhere on the timeline, ends it. The film stays in view. A mouth change can be a laugh, a word or a yawn, so watch the scene before you decide. An empty list says whether nothing stood out, too few people were tested or nothing was measured.

**Read the timeline.** Full height is every tested viewer. Command = looks closer and Command 0 shows the whole film. Click a scene’s name to go to its start, or a note’s mark to go to its frame.

**Work by scene.** The app suggests scenes from the shots. Ask for fewer or more, rename, merge and split them. Command Z undoes a scene edit or brings back a deleted note. Each card compares the scene with the same viewers in the rest of the film. When five or more people left early, the scene’s figure still counts them and the comparison says how many it covers.

**Compare two cuts.** Compare with needs two audiences. The app refuses when participant codes show that someone saw both cuts. Anonymous sessions cannot show that, so keep those audiences separate yourself. Each moment is marked changed, no clear change, cut out, not matched or too few viewers, with counts where there are any. No clear change does not mean the same: small audiences show only large changes. A noise in one room can look like a change, so check the screenings.

**Write notes.** Press M at any frame, or the pencil on a moment to cover its whole length. Start here and End here move a note to the playhead. A moment’s count stays with its moment, so Start here removes it. Unfinished words survive closing the window.

**Hand it over.** Save report makes a PDF that opens with who was counted and the strongest moments. Export for the edit writes markers for Resolve, Avid, Premiere and Final Cut, or a CSV. Check the first frame’s timecode first. No marker file has yet been opened in a real editing app, so check one marker by eye before relying on the rest.

**Withdraw a guest.** Choose Withdraw a session and type the 8-character code from the guest’s receipt. The studio then refuses later imports of that session. It removes expired guest contributions as it opens. Copies saved elsewhere, such as reports, exports and backups, need the study’s own deletion procedure.

Update the studio before the screening devices. An older studio refuses packages from a newer device.
