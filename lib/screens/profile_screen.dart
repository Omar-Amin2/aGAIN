import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/public_profile.dart';
import '../services/photo_service.dart';
import '../state/account_controller.dart';
import '../state/coach_gate.dart';
import '../state/coach_streams.dart';
import '../state/profile_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/profile_avatar.dart';
import 'progress_photos_screen.dart' show explainPhotoFailure;

T _maybeWatch<T>(BuildContext context, T fallback) {
  try {
    return context.watch<T>();
  } on ProviderNotFoundException {
    return fallback;
  }
}

/// Profile: the photo, name and contact details a linked coach or client
/// sees (spec §4). Shown for every signed-in account; the bio and gym lines
/// are coach features and wait for [CoachGate].
///
/// The name is required: it is also the account's, and `profiles/{uid}`
/// can't be written without one.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _whatsapp = TextEditingController();
  final _phone = TextEditingController();
  final _instagram = TextEditingController();
  final _bio = TextEditingController();
  final _gym = TextEditingController();

  /// The profile the fields were filled from; they fill again from the first
  /// one that arrives (the stream is a moment behind) unless the lifter has
  /// started typing.
  PublicProfile? _seeded;
  var _touched = false;
  var _dirty = false;

  @override
  void initState() {
    super.initState();
    final profile = context.read<ProfileController>();
    final settings = context.read<SettingsController>();
    final account = context.read<AccountController>();
    final typed = settings.displayName.trim();
    _name.text = profile.profile?.name ?? (typed.isNotEmpty ? typed : account.user?.displayName ?? '');
    _seed(profile.profile);
    _dirty = _canSave;
    profile.clearError();
  }

  void _seed(PublicProfile? p) {
    if (p == null || _seeded != null) return;
    _seeded = p;
    _name.text = p.name;
    _whatsapp.text = p.whatsapp ?? '';
    _phone.text = p.phone ?? '';
    _instagram.text = p.instagram == null ? '' : '@${p.instagram}';
    _bio.text = p.bio ?? '';
    _gym.text = p.gym ?? '';
    _dirty = false;
  }

  @override
  void dispose() {
    for (final c in [_name, _whatsapp, _phone, _instagram, _bio, _gym]) {
      c.dispose();
    }
    super.dispose();
  }

  void _edited([String? _]) {
    _touched = true;
    final next = _canSave;
    if (next != _dirty) setState(() => _dirty = next);
  }

  static String _stripAt(String s) {
    final t = s.trim();
    return t.startsWith('@') ? t.substring(1) : t;
  }

  bool get _canSave {
    final p = _seeded;
    if (p == null) return _touched || _name.text.trim().isNotEmpty;
    return _name.text.trim() != p.name ||
        _whatsapp.text.trim() != (p.whatsapp ?? '') ||
        _phone.text.trim() != (p.phone ?? '') ||
        _stripAt(_instagram.text) != (p.instagram ?? '') ||
        _gym.text.trim() != (p.gym ?? '') ||
        _bio.text.trim() != (p.bio ?? '');
  }

  ({bool isCoach, bool isClient}) _roles(BuildContext context, PublicProfile? stored) {
    final coachEnabled = context.watch<CoachGate>().enabled;
    if (!coachEnabled) return (isCoach: false, isClient: false);
    final myCoach = _maybeWatch<MyCoach>(context, const NoCoach());
    final clients = _maybeWatch<List<ClientSummary>?>(context, null);
    return effectiveCoachingRoles(profile: stored, myCoach: myCoach, clients: clients);
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final controller = context.read<ProfileController>();
    final messenger = ScaffoldMessenger.of(context);
    final coachEnabled = context.read<CoachGate>().enabled;
    final stored = controller.profile;
    final myCoach = _readOrNull<MyCoach>(context);
    final clients = _readOrNull<List<ClientSummary>?>(context);
    final roles = coachEnabled
        ? effectiveCoachingRoles(profile: stored, myCoach: myCoach, clients: clients)
        : (isCoach: false, isClient: false);
    final showCoaching = roles.isCoach || roles.isClient;
    final ok = await controller.save(
      name: _name.text,
      whatsapp: showCoaching ? _whatsapp.text : stored?.whatsapp,
      phone: showCoaching ? _phone.text : stored?.phone,
      instagram: showCoaching ? _instagram.text : stored?.instagram,
      bio: roles.isCoach ? _bio.text : stored?.bio,
      gym: roles.isCoach ? _gym.text : stored?.gym,
    );
    if (ok && mounted) {
      setState(() {
        _seeded = controller.profile;
        _touched = false;
        _dirty = false;
      });
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Profile saved'))));
    }
  }

  T? _readOrNull<T>(BuildContext context) {
    try {
      return context.read<T>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  Future<void> _changePhoto() async {
    final controller = context.read<ProfileController>();
    final photos = context.read<PhotoService>();
    final source = photos.cameraSupported
        ? await showAdaptiveChooser<ImageSource>(
            context,
            title: tr('Change photo'),
            options: [
              ChooserOption(value: ImageSource.camera, label: tr('Take a photo'), icon: AppIcons.camera),
              ChooserOption(value: ImageSource.gallery, label: tr('Choose from library'), icon: AppIcons.gallery),
            ],
          )
        : ImageSource.gallery;
    if (source == null || !mounted) return;
    try {
      final file = source == ImageSource.camera ? await photos.takeAvatarPhoto() : await photos.chooseAvatarPhoto();
      if (file == null || !mounted) return;
      await controller.setPhoto(file);
    } on PhotoException catch (e) {
      if (mounted) await explainPhotoFailure(context, e.failure);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final controller = context.watch<ProfileController>();
    final uid = context.select<AccountController, String?>((a) => a.user?.uid) ?? '';
    final roles = _roles(context, controller.profile);
    final showCoaching = roles.isCoach || roles.isClient;
    // Filled as soon as the stored profile arrives, unless typing began.
    if (!_touched && _seeded == null && controller.profile != null) _seed(controller.profile);
    final busy = controller.busy;
    final hasPhoto = (controller.profile?.photoVersion ?? 0) > 0;
    final error = controller.error;
    final coachingFields = <Widget>[
      if (showCoaching) ...[
        _contact(
          controller: _whatsapp,
          label: tr('WhatsApp'),
          icon: Icons.chat_outlined,
          hint: '+20 10 1234 5678',
          type: TextInputType.phone,
          busy: busy,
          validator: _phoneError,
        ),
        _contact(
          controller: _phone,
          label: tr('Phone'),
          icon: Icons.call_outlined,
          hint: '+20 10 1234 5678',
          type: TextInputType.phone,
          busy: busy,
          validator: _phoneError,
        ),
        _contact(
          controller: _instagram,
          label: tr('Instagram'),
          icon: Icons.alternate_email_rounded,
          hint: '@handle',
          type: TextInputType.url,
          busy: busy,
          last: !roles.isCoach,
          validator: (v) {
            final handle = _stripAt(v ?? '');
            return handle.isEmpty || ProfileLimits.instagram.hasMatch(handle)
                ? null
                : tr('Use letters, numbers, dots and underscores, up to 30.');
          },
        ),
        if (roles.isCoach) ...[
          TextFormField(
            controller: _gym,
            enabled: !busy,
            textInputAction: TextInputAction.next,
            inputFormatters: [LengthLimitingTextInputFormatter(ProfileLimits.gym)],
            onChanged: _edited,
            decoration: _fieldDecoration(tr('Gym'), Icons.fitness_center_rounded),
          ),
          TextFormField(
            controller: _bio,
            enabled: !busy,
            minLines: 2,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [LengthLimitingTextInputFormatter(ProfileLimits.bio)],
            onChanged: _edited,
            decoration: _fieldDecoration(tr('About you'), Icons.notes_rounded, alignLabelWithHint: true),
          ),
        ],
      ],
    ];
    return GlassScaffold(
      maxWidth: kFormMaxWidth,
      appBar: AppBar(title: Text(tr('Profile'))),
      bottom: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null) ...[
              InlineError(error, textAlign: TextAlign.center),
              const SizedBox(height: AppSpacing.sm),
            ],
            if (_dirty || busy)
              PrimaryButton(
                label: tr('Save'),
                loading: busy,
                onPressed: busy || !controller.loaded ? null : _save,
              )
            else
              GlassButton(
                label: tr('Save'),
                expand: true,
                height: 54,
                onPressed: !controller.loaded ? null : _save,
              ),
          ],
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
          children: [
            Center(
              child: ProfileAvatar(
                uid: uid,
                version: controller.profile?.photoVersion,
                name: _name.text,
                size: 96,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.sm,
              children: [
                AdaptiveTextButton(label: tr('Change photo'), onPressed: busy ? null : _changePhoto),
                if (hasPhoto)
                  AdaptiveTextButton(
                    label: tr('Remove photo'),
                    isDestructiveAction: true,
                    onPressed: busy ? null : controller.removePhoto,
                  ),
              ],
            ),
            SectionLabel(tr('Basic info')),
            GlassPanel(
              padding: EdgeInsets.zero,
              child: TextFormField(
                controller: _name,
                enabled: !busy,
                textCapitalization: TextCapitalization.words,
                textInputAction: showCoaching ? TextInputAction.next : TextInputAction.done,
                autofillHints: const [AutofillHints.name],
                inputFormatters: [LengthLimitingTextInputFormatter(ProfileLimits.name)],
                decoration: _fieldDecoration(tr('Name'), Icons.person_outline_rounded),
                // Rebuilds the avatar's initial as it is typed.
                onChanged: (_) => setState(() {
                  _touched = true;
                  _dirty = _canSave;
                }),
                validator: (v) => (v ?? '').trim().isEmpty ? tr('Enter your name.') : null,
              ),
            ),
            if (showCoaching) ...[
              SectionLabel(tr('Coaching profile')),
              GlassPanel(
                padding: EdgeInsets.zero,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < coachingFields.length; i++) ...[
                      if (i > 0) Divider(color: p.glassBorder, height: 1, indent: 56, endIndent: 16),
                      coachingFields[i],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                roles.isCoach && roles.isClient
                    ? tr('Your coach and your clients see this. Nobody else does.')
                    : roles.isCoach
                        ? tr('Your clients see this. Nobody else does.')
                        : tr('Your coach sees this. Nobody else does.'),
                style: TextStyle(color: p.textSecondary, fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String? _phoneError(String? v) {
    final t = (v ?? '').trim();
    return t.isEmpty || ProfileLimits.normalizePhone(t) != null
        ? null
        : tr('Enter the number with its country code, like +20 10…');
  }

  /// Borderless input decoration aligned to sit cleanly inside a [GlassPanel].
  static InputDecoration _fieldDecoration(
    String label,
    IconData icon, {
    String? hint,
    bool alignLabelWithHint = false,
  }) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        alignLabelWithHint: alignLabelWithHint,
        filled: false,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: AppSpacing.md),
        prefixIconConstraints: const BoxConstraints(minWidth: 50, minHeight: 48),
        prefixIcon: Padding(
          padding: const EdgeInsetsDirectional.only(start: AppSpacing.lg, end: AppSpacing.md),
          child: Icon(icon, size: 22),
        ),
      );

  /// A number or a handle: typed left to right in every language, as it is
  /// written, whatever the field's label reads in.
  Widget _contact({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required String hint,
    required TextInputType type,
    required bool busy,
    required String? Function(String?) validator,
    bool last = false,
  }) =>
      TextFormField(
        controller: controller,
        enabled: !busy,
        keyboardType: type,
        textDirection: TextDirection.ltr,
        autocorrect: false,
        enableSuggestions: false,
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        onChanged: _edited,
        validator: validator,
        decoration: _fieldDecoration(label, icon, hint: hint),
      );
}
