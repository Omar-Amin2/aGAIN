import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/cloud/avatar_storage.dart';
import '../theme/app_palette.dart';

/// A person's profile photo in a circle (`BoxFit.cover`), or their name's
/// first letter on the accent while there is no photo, it is still
/// downloading, or it can't be fetched (offline with nothing cached).
class ProfileAvatar extends StatelessWidget {
  const ProfileAvatar({super.key, required this.uid, this.version, required this.name, this.size = 40});

  final String uid;

  /// `profiles/{uid}.photoVersion`; null or 0 when there is no photo.
  final int? version;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final v = version;
    final initial = name.trim().isEmpty ? '?' : String.fromCharCode(name.trim().runes.first).toUpperCase();
    final fallback = Center(
      child: Text(
        initial,
        style: TextStyle(color: p.accentText, fontSize: size * 0.42, fontWeight: FontWeight.w700),
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(shape: BoxShape.circle, color: p.accent.withValues(alpha: 0.16)),
        child: v == null || v <= 0
            ? fallback
            : _AvatarImage(key: ValueKey('$uid/$v'), uid: uid, version: v, fallback: fallback),
      ),
    );
  }
}

class _AvatarImage extends StatefulWidget {
  const _AvatarImage({super.key, required this.uid, required this.version, required this.fallback});

  final String uid;
  final int version;
  final Widget fallback;

  @override
  State<_AvatarImage> createState() => _AvatarImageState();
}

class _AvatarImageState extends State<_AvatarImage> {
  File? _file;
  var _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final storage = context.read<AvatarStorage>();
    _file = storage.local(widget.uid, widget.version);
    if (_file == null) {
      storage.cached(widget.uid, widget.version).then((f) {
        if (mounted && f != null) setState(() => _file = f);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _file;
    if (f == null) return widget.fallback;
    return Image.file(
      f,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => widget.fallback,
    );
  }
}
