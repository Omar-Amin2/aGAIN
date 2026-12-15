# Demo plan: Tuesday, 15 minutes, live app on the projector

The team split is confirmed. **The 5-minute pitch: Abdel-Rahman.**

## Running order

One story: a lifter uses the app alone, then a coach joins.

| Clock | Who | Shows | Device | Project requirements covered |
|---|---|---|---|---|
| 0:00–2:00 | George | Home, Start workout › Start a day, log sets, rest timer, Wi-Fi off | iPhone | Local storage, UI/UX |
| 2:00–3:45 | Mohamed | Programs, days, exercises, Plan with AI | iPhone | Navigation, Provider, database, AI |
| 3:45–5:30 | Abdullah | History, trends, measures | iPhone | Live lists, UI/UX |
| 5:30–7:30 | Abdel-Rahman | Account, **Pro/paywall**, settings, Arabic, AI form check with a saved clip | iPhone | Auth, profile, in-app purchase, AI, camera/gallery |
| 7:30–14:30 | Omar | Coach and client, including InBody (`demo-script.md`) | iPad + iPhone | Roles, REST API, security, push |
| 14:30–15:00 | Omar | One closing line, then questions | | |

**Sign-in:** don't sign out in front of the class. Close the app, reopen it, and say the session
persisted.

## The projector

Two simulators on the laptop: **iPad = coach** ("Omar"), **iPhone 17 = client** ("Alex Demo", sample
data). Open Xcode's **Device Hub** and put them side by side. Both are signed in to demo accounts with
Pro until 21 December, and are not linked to each other.

The "Demo plan" template is saved on the coach. The sample InBody sheet (`inbody-sample.png`) is the
first photo on the iPhone.

## Watch out

- **Verify your email** banner shows on Account (Abdel-Rahman's part). Say it is a new demo account.
- **Paywall (Abdel-Rahman):** iPhone › Settings › Account › Manage subscription, scroll to Plans. It says
  "Test store", so nothing is charged; don't press Continue. The page also says "AGAIN is made by one
  person".
- **AI is on a free tier:** form check and PDF import can fail now and then. Try once more, then move on.
- The iPhone's Home shows today's workout as **Done** and Programs has an ended program, **Test run**,
  both left from testing. They look like normal history.
- Two form-check videos are in the iPhone's Photos (Omar tested the check). The coach plan PDF is on the
  iPad under On My iPad, and in the laptop's Downloads. **Plan with AI** has not been tried here.

## Before 1:45

1. Send the group message (`group-message.txt`).
2. Try Plan with AI once.
3. One full timed run. At the end, **End coaching** so the invite is live.
