import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/public_profile.dart';
import '../services/photo_service.dart';
import '../state/account_controller.dart';
import '../state/coach_gate.dart';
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

  @override
  void initState() {
    super.initState();
    final profile = context.read<ProfileController>();
    final settings = context.read<SettingsController>();
    final account = context.read<AccountController>();
    final typed = settings.displayName.trim();
    _name.text = profile.profile?.name ?? (typed.isNotEmpty ? typed : account.user?.displayName ?? '');
    _seed(profile.profile);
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
  }

  @override
  void dispose() {
    for (final c in [_name, _whatsapp, _phone, _instagram, _bio, _gym]) {
      c.dispose();
    }
    super.dispose();
  }

  void _edited([String? _]) => _touched = true;

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final controller = context.read<ProfileController>();
    final messenger = ScaffoldMessenger.of(context);
    // Bio and gym are a coach's: hidden unless this account coaches; what is
    // stored stays.
    final shown = context.read<CoachGate>().canCoach;
    final stored = controller.profile;
    final ok = await controller.save(
      name: _name.text,
      whatsapp: _whatsapp.text,
      phone: _phone.text,
      instagram: _instagram.text,
      bio: shown ? _bio.text : stored?.bio,
      gym: shown ? _gym.text : stored?.gym,
    );
    if (ok && mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Profile saved'))));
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
    final coach = context.watch<CoachGate>().canCoach;
    final uid = context.select<AccountController, String>((a) => a.user?.uid ?? '');
    // Filled as soon as the stored profile arrives, unless typing began.
    if (!_touched && _seeded == null && controller.profile != null) _seed(controller.profile);
    final busy = controller.busy;
    final hasPhoto = (controller.profile?.photoVersion ?? 0) > 0;
    final error = controller.error;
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
            PrimaryButton(label: tr('Save'), loading: busy, onPressed: busy || !controller.loaded ? null : _save),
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
            const SizedBox(height: AppSpacing.md),
            GlassPanel(
              child: Column(
                children: [
                  TextFormField(
                    controller: _name,
                    enabled: !busy,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [AutofillHints.name],
                    inputFormatters: [LengthLimitingTextInputFormatter(ProfileLimits.name)],
                    decoration: InputDecoration(labelText: tr('Name'), prefixIcon: const Icon(Icons.person_outline_rounded)),
                    // Rebuilds the avatar's initial as it is typed.
                    onChanged: (_) => setState(() => _touched = true),
                    validator: (v) => (v ?? '').trim().isEmpty ? tr('Enter your name.') : null,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _contact(
                    controller: _whatsapp,
                    label: tr('WhatsApp'),
                    icon: Icons.chat_outlined,
                    hint: '+20 10 1234 5678',
                    type: TextInputType.phone,
                    busy: busy,
                    validator: _phoneError,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _contact(
                    controller: _phone,
                    label: tr('Phone'),
                    icon: Icons.call_outlined,
                    hint: '+20 10 1234 5678',
                    type: TextInputType.phone,
                    busy: busy,
                    validator: _phoneError,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _contact(
                    controller: _instagram,
                    label: tr('Instagram'),
                    icon: Icons.alternate_email_rounded,
                    hint: '@handle',
                    type: TextInputType.url,
                    busy: busy,
                    last: !coach,
                    validator: (v) {
                      final handle = (v ?? '').trim().replaceFirst(RegExp(r'^@'), '');
                      return handle.isEmpty || ProfileLimits.instagram.hasMatch(handle)
                          ? null
                          : tr('Use letters, numbers, dots and underscores, up to 30.');
                    },
                  ),
                  if (coach) ...[
                    const SizedBox(height: AppSpacing.md),
                    TextFormField(
                      controller: _gym,
                      enabled: !busy,
                      textInputAction: TextInputAction.next,
                      inputFormatters: [LengthLimitingTextInputFormatter(ProfileLimits.gym)],
                      onChanged: _edited,
                      decoration: InputDecoration(labelText: tr('Gym'), prefixIcon: const Icon(Icons.fitness_center_rounded)),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    TextFormField(
                      controller: _bio,
                      enabled: !busy,
                      minLines: 2,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      inputFormatters: [LengthLimitingTextInputFormatter(ProfileLimits.bio)],
                      onChanged: _edited,
                      decoration: InputDecoration(labelText: tr('About you'), alignLabelWithHint: true),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              coach
                  ? tr('Your coach and your clients see this. Nobody else does.')
                  : tr('Anyone you link with sees this. Nobody else does.'),
              style: TextStyle(color: p.textSecondary, fontSize: 13),
            ),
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
        decoration: InputDecoration(labelText: label, hintText: hint, prefixIcon: Icon(icon)),
      );
}
