/// The hosted privacy policy and account-deletion pages. Their sources are
/// `docs/legal/` (Markdown) and `docs/site/` (the static pages), served by
/// Firebase Hosting on the project's default site once deployed
/// (`firebase deploy --only hosting`, manual-steps.md). Play and the App
/// Store want both addresses in the store listing, and the privacy policy
/// reachable inside the app (Settings and the account screen link it).
abstract final class LegalLinks {
  /// Firebase Hosting site `againgym` on project `workout-tracker-csen1114` (launch, 13 Oct);
  /// the project's default site serves the same pages, for links already out.
  static const host = 'againgym.web.app';

  /// `docs/site/privacy.html` (Hosting's `cleanUrls` drops the extension).
  static final privacyPolicy = Uri.https(host, '/privacy');

  /// `docs/site/delete-account.html`: how to delete the account, in the app
  /// or without it (Play's account-deletion URL).
  static final deleteAccount = Uri.https(host, '/delete-account');

  /// `docs/site/support.html`: the stores' support URL (launch, 12 Oct).
  static final support = Uri.https(host, '/support');

  /// `docs/site/terms.html`: the terms of use, linked by the Pro screen's
  /// plans (App Store guideline 3.1.2, Play's subscriptions policy) and the
  /// App Store description. It names Apple's standard EULA as the licence
  /// for App Store copies and adds the free promise, lifetime and shutdown
  /// clauses, which that EULA doesn't cover.
  static final terms = Uri.https(host, '/terms');
}
