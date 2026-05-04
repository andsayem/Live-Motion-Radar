import 'package:flutter/material.dart';
import 'package:upmeter/screens/home_screen.dart';

void main() {
  runApp(const UpMeterApp());
}

class UpMeterApp extends StatelessWidget {
  const UpMeterApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Live Motion Radar',
      theme: ThemeData.dark(),
      home: const HomeScreen(),
    );
  }
}
