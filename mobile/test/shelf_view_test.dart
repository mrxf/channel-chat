import 'package:agent_mobile/chat/chat_controller.dart';
import 'package:agent_mobile/core/prefs.dart';
import 'package:agent_mobile/shelf/shelf_hub.dart';
import 'package:agent_mobile/shelf/shelf_views.dart';
import 'package:agent_mobile/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('my stall shows mount card', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await Prefs.load();
    final chat = ChatController(prefs);
    final hub = ShelfHub(chat);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(body: Builder(builder: (c) => CustomScrollView(slivers: myStallSlivers(c, hub, prefs, false)))),
    ));
    await t.pump();
    expect(find.text('挂书籍'), findsOneWidget);
  });
}
