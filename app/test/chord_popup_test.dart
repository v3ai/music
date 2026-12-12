import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:music/core/transpose.dart';
import 'package:music/ui/sheet_view.dart';

void main() {
  Future<BuildContext> host(WidgetTester t) async {
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    }))));
    return ctx;
  }

  testWidgets('shows the tapped chord and closes on a tap', (t) async {
    final ctx = await host(t);
    showChordPopup(ctx, 'Asus4', shapeFor('Asus4'), const Offset(100, 100));
    await t.pumpAndSettle();
    expect(find.text('Asus4'), findsOneWidget);
    expect(find.text('x 0 2 2 3 0'), findsOneWidget);

    await t.tapAt(const Offset(5, 5)); // outside the popup
    await t.pumpAndSettle();
    expect(find.text('Asus4'), findsNothing);
  });

  testWidgets('a chord with no shape says so', (t) async {
    final ctx = await host(t);
    showChordPopup(ctx, 'N.C.', shapeFor('N.C.'), const Offset(780, 590)); // near the corner
    await t.pumpAndSettle();
    expect(find.text('No diagram for this chord'), findsOneWidget);
    await t.tap(find.text('N.C.')); // tapping the popup closes it too
    await t.pumpAndSettle();
    expect(find.text('N.C.'), findsNothing);
  });
}
