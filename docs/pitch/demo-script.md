# Demo script: coach and client (Tuesday, 1:45 PM)

Your part, about **7 minutes** of the 15 (7:30–14:30). **iPad = coach** ("Omar",
coach.demo@example.com). **iPhone 17 = client** ("Alex Demo", client.demo@example.com, sample data).
Both accounts have Pro until **21 December**. They are **not linked**, so you link them on stage.

## Tested on these two devices (Monday night)

Invite code → Enter code → Accept · send "Demo plan" → Open → Start this program · log 2 sets →
Finish → the coach sees it · ask for a check-in with InBody → scan the sheet → Send → the coach sees
it · push notifications both ways · End coaching → the coach loses access.

PDF import of `AGAIN-coach-plan.pdf` → 3 days, all 12 exercises matched in about 20 seconds → Send.

**Not tested:** QR camera scan (simulators have no camera).

## Before you go on

- Open both simulators side by side (Xcode › Device Hub). If the iPad app is in a small window, tap
  the three dots at its top, then the green button.
- Laptop on Wi-Fi (George turns it off, then back on). Phone hotspot as the spare network.
- Focus / Do Not Disturb off on both simulators.
- iPad on **Settings › Account**. iPhone on Home.

## The demo

| # | Device | Do | Say |
|---|---|---|---|
| 0 | — | | "Trainers here coach over WhatsApp and PDFs. I'll show the same job inside the app, with two accounts." |
| 1 | iPad | Settings › Account › **Clients** › **Invite a client** | "The coach gets a one-time code, a QR and a link. It expires in 7 days." |
| 2 | iPhone | Settings › Account › **Be a Client** (or **Coach**) › **Enter code** › type the 8 characters | "The client scans the QR; here there is no camera, so I type the code." |
| 3 | iPhone | Pause on the accept screen. Leave body data **off**. **Accept** | "Before accepting, the client sees exactly what is shared. Body weight is off unless they turn it on." |
| 4 | iPad | Open Alex › **Plan** › turn on **When Alex Demo finishes a workout** | "The client list is a live stream, so they appear without refreshing." |
| 5 | iPad | **Send a program** › From my templates › **Demo plan** › **Send** | "The coach never writes into the client's data. This goes through our Cloud Function." |
| 6 | iPhone | Back to Home, **scroll down** to the card from your coach › **Open** › **Start this program** | "Nothing changes on the client's phone until they accept." |
| 7 | iPhone | Start **Day 1** › log 2 sets › **Finish** › confirm › **Done** | "This is the normal app. It's saved on the phone first, then synced." |
| 8 | iPad | Alex › **Workouts**: open the new one | "It arrives on the coach's screen, set by set." |
| 8b | iPad | Alex › **Plan** › **Send a program** › **Import a PDF** › **Choose a PDF** › On My iPad › **AGAIN-coach-plan**. About 20 seconds: keep talking. Scroll the three days, then go back (no need to send). In a rehearsal, first tap **Choose another PDF** › **Drop it**, or the next run skips straight to the result | "Most coaches already have plans as PDFs. Gemini reads one into days and matches each exercise to our library." |
| 9 | iPad | **Check-ins** › **Ask for a check-in**: **InBody** on, **Photos** off, Weight stays on › **Ask now** | "A weekly check-in. It can repeat, and ask for photos or an InBody scan." |
| 10 | iPhone | Home, scroll down › check-in card › **Open** › InBody **Scan a sheet** › **Choose a photo** › the sample sheet (first photo) › type weight **72.6** › **Save scan** | "The text is read on the phone, and the app asks me to check each value." |
| 11 | iPhone | Type **72.6** again in the check-in's **Weight** › **Send** | "The client chooses to send it, one check-in at a time." |
| 12 | iPad | Wait for the row to say **Answered** (30–60 seconds: keep talking), open it | "Body fat, muscle mass and visceral fat, next to the previous check-in." |
| 13 | iPhone | Settings › Account › Coach › **End coaching** | |
| 14 | iPad | Point at "You no longer coach this client." | "Access stops at once. The database rules enforce it, not just the app. The client keeps everything." |

**Running long?** Skip step 8b first, then step 4 (no workout notification) and step 12's details.

After a rehearsal between the same two accounts, step 5's button may read **Send a new version** and
step 6's **Use the new version**. Both are correct.

## If something fails

| Problem | Do | Say |
|---|---|---|
| Push doesn't arrive | Open the screen by hand; the card and lists update without it | "The push is a shortcut; the data is live either way." |
| Accept says the client already has a coach | iPhone: End coaching, then enter a new code | |
| Card or workout doesn't appear | Send the app to the background and back, on both | "Sync runs when the app comes forward." |
| Network is down | Switch the laptop to the hotspot. Still down: log a workout on the iPhone | "Logging never needs the network. It syncs later." |
| PDF import shows an error | Skip it: "It's on a free AI tier, so it is sometimes busy." | |
| Coaching unusable | The two **Backup** slides after slide 6 | |

## Likely questions

- **How is the coach stopped from reading other people's data?** Firestore rules check a link document
  naming both accounts, with status active. There are 107 rule tests.
- **Where is the REST API?** Cloud Functions behind `againgym.web.app/api/coach/…`, with the Firebase
  ID token on every call.
- **State management?** Provider: ChangeNotifiers for actions, StreamProviders for live data.
- **Do not promise:** comments between coach and client, sending form videos to the coach, nutrition
  targets from the coach, payments, or selling a coach plan. They are in the design, not in the app.

## After the rehearsal

Leave the two accounts **unlinked** (step 13), so the invite is live on stage.
