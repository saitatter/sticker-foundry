import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'cache.dart';

/// What the signed-in session, offline packs and background jobs share.
abstract class StoreState extends ChangeNotifier {
  final AssetCache cache;
  late SharedPreferences prefs;
  late FoundryApi api;
  Json? user;
  List<Json> packs = [], publicPacks = [], teams = [], jobs = [];
  bool initialized = false, busy = false, offline = false, dark = false;
  String? error, notice;
  StoreState(this.cache);
  void changed() => notifyListeners();
  String get scope => '${api.baseUrl}|${user?['id']}';

  /// Reloads the packs and teams of the signed-in user.
  Future<void> refresh({Duration timeout = const Duration(seconds: 90)});

  /// Leaves offline mode if the server answers again.
  Future<void> reconnect();
}
