import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Uses the existing private storage policies; never makes photos public.
class ProfileAvatar extends StatefulWidget {
  const ProfileAvatar({super.key, required this.userId, this.size = 40, this.light = false, this.refresh = 0});
  final String userId;
  final double size;
  final bool light;
  final int refresh;
  @override
  State<ProfileAvatar> createState() => _ProfileAvatarState();
}
class _ProfileAvatarState extends State<ProfileAvatar> {
  late Future<String?> _photo;
  @override
  void initState() { super.initState(); _photo = _load(); }
  @override
  void didUpdateWidget(covariant ProfileAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId || oldWidget.refresh != widget.refresh) _photo = _load();
  }
  Future<String?> _load() async {
    try {
      final client = Supabase.instance.client;
      final row = await client.from('employee_self_service_details').select('photo_path').eq('user_id', widget.userId).maybeSingle();
      final path = row?['photo_path']?.toString().trim() ?? '';
      if (path.isEmpty) return null;
      return await client.storage.from('employee-private-documents').createSignedUrl(path, 600);
    } catch (_) { return null; }
  }
  @override
  Widget build(BuildContext context) {
    final fallback = Icon(Icons.person_rounded, size: widget.size * .62, color: widget.light ? Colors.white : const Color(0xFF1265C8));
    return Container(width: widget.size, height: widget.size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: widget.light ? Colors.white.withValues(alpha: .17) : const Color(0xFFE3EDFF), border: Border.all(color: widget.light ? Colors.white54 : const Color(0xFFD2E2FA))),
      child: ClipOval(child: FutureBuilder<String?>(future: _photo, builder: (context, snapshot) {
        final url = snapshot.data;
        if (url == null || snapshot.connectionState != ConnectionState.done) return Center(child: fallback);
        return Image.network(url, fit: BoxFit.cover, width: widget.size, height: widget.size, errorBuilder: (_, __, ___) => Center(child: fallback));
      })));
  }
}
