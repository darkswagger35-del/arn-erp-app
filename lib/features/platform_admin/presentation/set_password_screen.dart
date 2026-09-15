import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SetPasswordScreen extends StatefulWidget {
  const SetPasswordScreen({super.key});

  @override
  State<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends State<SetPasswordScreen> {
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final password = _password.text;
    if (password.length < 6) {
      _snack('Şifre en az 6 karakter olmalı.');
      return;
    }
    if (password != _repeat.text) {
      _snack('Şifreler aynı değil.');
      return;
    }
    if (Supabase.instance.client.auth.currentUser == null) {
      _snack('Davet oturumu bulunamadı. E-postadaki davet bağlantısını yeniden açın.');
      return;
    }
    setState(() => _busy = true);
    try {
      await Supabase.instance.client.auth.updateUser(UserAttributes(password: password));
      await Supabase.instance.client.auth.signOut();
      if (!mounted) return;
      _snack('Şifreniz oluşturuldu. Artık kullanıcı adınız/e-postanız ve kendi şifrenizle giriş yapabilirsiniz.');
      context.go('/login');
    } catch (e) {
      _snack('Şifre oluşturulamadı: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF061421),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(26),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(Icons.lock_reset_rounded, size: 48, color: Color(0xFF0A99A7)),
                    const SizedBox(height: 12),
                    const Text('MOTUS Şifrenizi Oluşturun', textAlign: TextAlign.center, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 7),
                    const Text('Bu şifre yalnızca size aittir. Süper Yönetici dahil hiç kimse mevcut şifrenizi göremez.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF65758A))),
                    const SizedBox(height: 22),
                    TextField(controller: _password, obscureText: _obscure, decoration: InputDecoration(labelText: 'Yeni Şifre', prefixIcon: const Icon(Icons.lock_outline), suffixIcon: IconButton(onPressed: ()=>setState(()=>_obscure=!_obscure), icon: Icon(_obscure?Icons.visibility_outlined:Icons.visibility_off_outlined)))),
                    const SizedBox(height: 12),
                    TextField(controller: _repeat, obscureText: _obscure, onSubmitted: (_)=>_save(), decoration: const InputDecoration(labelText: 'Yeni Şifre Tekrar', prefixIcon: Icon(Icons.lock_outline))),
                    const SizedBox(height: 18),
                    FilledButton.icon(onPressed: _busy ? null : _save, icon: const Icon(Icons.check_rounded), label: Text(_busy ? 'Kaydediliyor...' : 'Şifremi Oluştur')),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
