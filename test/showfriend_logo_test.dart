import 'package:eventfriend/showfriend_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('logo van ShowFriend houdt zijn maat in een knop', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            appBar: AppBar(actions: [
      IconButton(
          tooltip: 'Klok en draaiboek in ShowFriend',
          onPressed: () {},
          icon: const ShowFriendLogo()),
    ]))));
    expect(t.getSize(find.byType(ShowFriendLogo)), const Size(24, 24));
    expect(find.byTooltip('Klok en draaiboek in ShowFriend'), findsOneWidget);
  });
}
