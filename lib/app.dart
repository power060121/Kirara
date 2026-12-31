import 'package:material_ui/material_ui.dart';

import 'ui/home_page.dart';

class XMediaApp extends StatelessWidget {
  const XMediaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'XMedia Downloader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1D9BF0)),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}
