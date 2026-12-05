import 'package:material_ui/material_ui.dart';

import 'theme_controller.dart';

/// Menu that switches light / dark / system and remembers the choice.
class ThemeButton extends StatelessWidget {
  const ThemeButton({super.key, required this.controller});

  final ThemeController controller;

  @override
  Widget build(BuildContext context) {
    final icon = switch (controller.mode) {
      ThemeMode.light => Icons.light_mode_outlined,
      ThemeMode.dark => Icons.dark_mode_outlined,
      ThemeMode.system => Icons.brightness_auto_outlined,
    };

    return PopupMenuButton<ThemeMode>(
      tooltip: 'Tema',
      icon: Icon(icon),
      initialValue: controller.mode,
      onSelected: controller.set,
      itemBuilder: (context) => const [
        PopupMenuItem(value: ThemeMode.system, child: Text('Sistem')),
        PopupMenuItem(value: ThemeMode.light, child: Text('Açık')),
        PopupMenuItem(value: ThemeMode.dark, child: Text('Koyu')),
      ],
    );
  }
}
