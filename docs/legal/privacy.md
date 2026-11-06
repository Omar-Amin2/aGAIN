# Privacy policy: AGAIN

_Last updated: 18 October 2026._

AGAIN is a workout log. It works fully without an account, and everything you log
stays on your phone unless you turn on backup.

## Without an account

Your workouts, sets, routines, programs, custom exercises, goals, body measurements, progress
photos and settings are stored on your phone only. We don't receive any of it. There are no ads,
no analytics and no tracking in the app.

## InBody scans

When you scan an InBody result sheet (a Pro feature), the app reads the photo on your phone with
the phone's own text recognition (Apple Vision on iPhone, Google's ML Kit through Google Play
services on Android). The photo is not sent to us or to anyone else. You check every value before
it is saved, and the values are saved as body measurements. The sheet photo is kept on your phone
with the scan until you delete the scan. It is never uploaded and is not in backup files.

## Crash reports

When the app crashes or hits an unexpected error, it sends a crash report to Google Firebase
Crashlytics: what went wrong in the code, the phone model, system version, app version and a
random id for this install. It contains nothing you logged (no workouts, names or measurements),
and we use it only to fix bugs. When buying or restoring Pro fails, it sends the same kind of
report naming only the step and the store's error code (for example "purchase: network"), so we
can see why buying didn't work; nothing about what you tapped or looked at.

## App updates

Small fixes can reach the app without a store update. To check for one, the app sends Shorebird
(the service that delivers them) the app's version and the phone's platform; nothing about you
or your workouts.

## With backup and sync (optional)

If you create an account (Google, email or, on iPhone, Apple) and agree to backup, the app copies
to your account:

- workouts and their sets, routines and programs, your own exercises (and changes you made to
  library exercises), and goals;
- body measurements (weight, body fat, tape measurements, and the values of InBody scans) and
  your height **only** if you also
  turn on "Include body measurements". Turning it off later erases them from your account;
- progress photos **only** if you turn on "Back up progress photos" (a Pro feature; off unless you
  turn it on, in Settings › Back up & sync or on the Progress photos screen): each image, and its
  date, note and the measurements it is linked to. Deleting a photo in the app deletes its copy
  from your account; turning the switch off deletes every copy from your account except the
  photos you are sharing with your coach, which stay until you stop sharing them or coaching ends
  (the photos on your phones stay); deleting your account deletes them all. If Pro ends, new photos stay on the
  phone and the ones already backed up stay in your account until you delete them;
- for each phone, a small status record (app version, time of the last sync, how many changes
  are waiting), so sync problems can be found.

**Never uploaded:** machine photos, InBody sheet photos, preferences such as theme and rest timer
sounds, and progress photos while their switch is off.

Your account and its data are stored in Google Firebase (Authentication and Cloud Firestore)
in the EU (`eur3`); backed-up progress photos are in Cloud Storage for Firebase, also in the EU
(`europe-west1`). The data is encrypted in transit and at rest. Only you can read it: the
database and storage rules allow access to your own account only. We don't sell it or use it
for ads.

## AI apps (optional)

If you connect an AI app (such as Claude or ChatGPT) in Settings › Plan with AI › Connect an app, that
app can read the routines, programs and recent workouts in your backed-up account, create or
change routines, move them into or out of programs and rename programs. It can delete a routine,
which it is told to do only after you confirm in that app; your past workouts stay. Our server
keeps a copy of a routine it deleted for 30 days, so the AI app can put it back, then erases it;
deleting your account erases it at once. It can't
delete your workouts, programs or account. What you ask it, and what it reads, are also handled under
that AI app's own privacy policy. Deleting your account disconnects every AI app.

Connecting an AI app is part of Pro once Pro is on sale. Then, when you connect one or it uses
your routines, our server asks RevenueCat (see Purchases) whether your account has Pro, with your
account id, and keeps its latest answer, which goes when you delete your account.

## Purchases

If you buy Pro, the purchase is handled by Apple or Google and by RevenueCat (a US company that
checks purchases for us). RevenueCat receives your account id (or, if you haven't signed in, a
random id made for this phone) and your purchase history, not your workouts.

If you start a free trial (Pro Yearly's 7 days), the app sets one reminder on your phone for two
days before the trial ends, only while the subscription is set to renew. It uses the trial's end
date and whether it renews, from the store's answer on your phone; it is made and kept on the
phone, nothing is sent anywhere for it, and it shows only if you allow the app's notifications.

## Apple Health

If you turn on "Save workouts to Apple Health", each finished workout (its start, end and type)
is written to the Health app on your iPhone. It goes from the app to Health on the phone; we
don't receive it. The app doesn't read anything from Health.

## Your choices

- Turn backup off at any time in Settings › Back up & sync, and choose to erase the cloud copy.
- Turn "Back up progress photos" off at any time: every copy in your account is deleted, except
  photos you are sharing with your coach, until you stop sharing them or coaching ends.
- Sign out and keep your workouts on the phone, or remove them from the phone.
- Delete your account in the app (Settings › Back up & sync › Delete account), or see
  [how to delete your account](delete-account.md) without the app. Deleting it erases
  everything stored in your account.
- Export your workouts (CSV) or a full backup file at any time; no account needed.

## Children

The app isn't directed at children under 13, and accounts aren't meant for them.

## Contact

Questions or requests: againapp.support@gmail.com.
