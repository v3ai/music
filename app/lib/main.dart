import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app.dart';
import 'core/env.dart';
import 'core/incoming.dart';
import 'core/test_hooks.dart';
import 'core/web.dart';
import 'ui/nav.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  Incoming.start(args);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Colors.black,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  await App.init();
  if (isWeb && Uri.base.queryParameters.containsKey('test')) installTestHooks();
  runApp(const MusicApp());
}

class MusicApp extends StatelessWidget {
  const MusicApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'music',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        darkTheme: buildTheme(),
        themeMode: ThemeMode.dark,
        navigatorKey: Nav.rootKey,
        scaffoldMessengerKey: Nav.messenger,
        home: const Shell(),
        builder: isWeb ? (context, child) => _SafeArea(child: child!) : null,
      );
}

/// The web app on an iPhone: keep clear of the notch, status bar and home bar, which
/// Flutter's web engine doesn't report (the app draws edge to edge from the home screen).
class _SafeArea extends StatefulWidget {
  const _SafeArea({required this.child});
  final Widget child;

  @override
  State<_SafeArea> createState() => _SafeAreaState();
}

class _SafeAreaState extends State<_SafeArea> {
  var _insets = EdgeInsets.zero;

  @override
  void initState() {
    super.initState();
    _measure();
    onResize(() => Future.delayed(const Duration(milliseconds: 100), _measure));
  }

  void _measure() {
    final (t, r, b, l) = safeInsets();
    final e = EdgeInsets.fromLTRB(l, t, r, b);
    if (e != _insets && mounted) setState(() => _insets = e);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    EdgeInsets most(EdgeInsets a) => EdgeInsets.fromLTRB(
        a.left > _insets.left ? a.left : _insets.left,
        a.top > _insets.top ? a.top : _insets.top,
        a.right > _insets.right ? a.right : _insets.right,
        // the keyboard covers the home bar
        mq.viewInsets.bottom > 0 ? a.bottom : (a.bottom > _insets.bottom ? a.bottom : _insets.bottom));
    return MediaQuery(data: mq.copyWith(padding: most(mq.padding), viewPadding: most(mq.viewPadding)), child: widget.child);
  }
}
