# AGAIN

- **What's left to publish on both stores** lives in `docs/release/publish-checklist.md`: one
  list, in order, with the commands and the owner-only STOPs. Start there for any release work.
- **Release builds** compile only with `--dart-define-from-file=config/billing.json` (the
  RevenueCat public keys and `FOUNDERS_OPENS`; git-ignored, copied from
  `config/billing.example.json`), or with `--dart-define=PRO_SALES=off` and neither for a build
  that sells nothing (`BillingConfig.releaseSetupChecked`, `docs/plan/store-setup.md` §5).
