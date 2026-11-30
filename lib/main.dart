import 'package:flutter/material.dart';
import 'core.dart';
import 'screens.dart';

final state = AppState();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await state.init();
  runApp(const ReadLearnApp());
}

class ReadLearnApp extends StatelessWidget {
  const ReadLearnApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'اقرأ وتعلّم',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        builder: (c, w) => Directionality(textDirection: TextDirection.rtl, child: w!),
        home: LibraryScreen(state: state),
      );
}
