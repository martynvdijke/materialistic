import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/item.dart';
import '../../core/network/hn_auth_service.dart';

/// Owns the signed-in Hacker News account and protected actions.
///
/// Only the username is persisted; the password is never written to disk. The
/// HN session cookie (kept by [HnAuthService]) authenticates protected actions,
/// and a single front-page fetch on restore makes sure a saved username alone
/// is never treated as logged in.
class AuthController extends ChangeNotifier {
  AuthController(this._service, this._storage, this._preferences);

  static const _usernameKey = 'hn_username';

  final HnAuthService _service;
  final FlutterSecureStorage _storage;
  final SharedPreferences _preferences;

  String? _username;
  bool _loading = true;

  String? get username => _username;
  bool get isLoggedIn => _username != null;
  bool get loading => _loading;

  Future<void> restore() async {
    final saved = await _storage.read(key: _usernameKey);
    if (saved != null) {
      final valid = await _service.validateSession(saved);
      if (valid) {
        _username = saved;
      } else {
        await _storage.delete(key: _usernameKey);
        await _preferences.remove('pref_username');
      }
    }
    _loading = false;
    notifyListeners();
  }

  Future<AuthResult> login({
    required String username,
    required String password,
    bool createAccount = false,
    String? email,
  }) async {
    final result = await _service.login(
      username: username,
      password: password,
      createAccount: createAccount,
      email: email,
    );
    if (result.success) {
      _username = username;
      await _storage.write(key: _usernameKey, value: username);
      await _preferences.setString('pref_username', username);
      notifyListeners();
    }
    return result;
  }

  Future<void> logout() async {
    _username = null;
    await _service.clearSession();
    await _storage.delete(key: _usernameKey);
    await _preferences.remove('pref_username');
    notifyListeners();
  }

  Future<bool> vote(Item item) async {
    if (!isLoggedIn) return false;
    return _service.vote(itemId: item.id);
  }

  Future<bool> comment(Item parent, String text) async {
    if (!isLoggedIn) return false;
    return _service.comment(parentId: parent.id, text: text);
  }

  Future<bool> submit({
    required String title,
    String? url,
    String? text,
  }) async {
    if (!isLoggedIn) return false;
    return _service.submit(title: title, url: url, text: text);
  }
}
