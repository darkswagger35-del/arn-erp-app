import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'auth_provider.dart';

final platformAdminStatusProvider = FutureProvider<bool>((ref) async {
  final session = ref.watch(authControllerProvider.select((s) => (s.isAuthenticated, s.profile?.id, s.profile?.companyId)));
  if (!session.$1 || session.$2 == null) return false;
  final client = Supabase.instance.client;
  try {
    return await client.rpc('motus_is_platform_admin').timeout(const Duration(seconds: 5)) == true;
  } catch (_) {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return await client.rpc('motus_is_platform_admin').timeout(const Duration(seconds: 5)) == true;
  }
});
