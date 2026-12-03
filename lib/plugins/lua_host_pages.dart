import 'package:lua_dardo_plus/lua.dart';

import 'plugin_page_navigation.dart';

/// Adds public navigation to the existing host table in each Lua VM.
void installLuaHostPages(
  LuaState lua, {
  required bool navigationAllowed,
  required Future<Object?> Function(String kind, Map<String, dynamic> spec)?
  uiExtensions,
}) {
  Future<int> navigate(LuaState state, {required bool push}) async {
    if (!navigationAllowed) {
      throw const FormatException('Navigation permission required');
    }
    if (push && state.type(1) != LuaType.luaString) {
      throw const FormatException('Expected a page ID');
    }
    final accepted = await uiExtensions?.call('pageNavigation', {
      'operation': push ? 'page_push' : 'page_pop',
      if (push) 'page': state.toStr(1),
    });
    state.pushBoolean(accepted == true);
    return 1;
  }

  final top = lua.getTop();
  try {
    lua.getGlobal('host');
    final host = lua.absIndex(-1);
    lua.newTable();
    final pages = lua.absIndex(-1);
    for (final page in PluginBuiltinPage.values) {
      lua.pushString(page.id);
      lua.setField(pages, page.id);
    }
    lua.pushDartFunction((state) {
      state.createTable(PluginBuiltinPage.values.length, 0);
      for (final page in PluginBuiltinPage.values) {
        state.pushString(page.id);
        state.rawSetI(-2, page.index + 1);
      }
      return 1;
    });
    lua.setField(pages, 'list');
    lua.pushDartFunctionAsync((state) => navigate(state, push: true));
    lua.setField(pages, 'page_push');
    lua.pushDartFunctionAsync((state) => navigate(state, push: false));
    lua.setField(pages, 'page_pop');

    // Older plugins call host.pages() to enumerate their own custom pages.
    lua.newTable();
    lua.getField(host, 'pages');
    lua.setField(-2, '__call');
    lua.setMetatable(pages);
    lua.setField(host, 'pages');
  } finally {
    lua.setTop(top);
  }
}
