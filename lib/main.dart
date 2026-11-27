import 'package:flutter/material.dart';

void main() => runApp(const EditApp());

class EditApp extends StatelessWidget {
  const EditApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: const Scaffold(
        body: Center(
          child: Text(
            'Edit App çalışıyor!',
            style: TextStyle(fontSize: 24),
          ),
        ),
      ),
    );
  }
}
