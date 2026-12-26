import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The output of yt-dlp. Follows the newest line until scrolled up.
class ToolLog extends StatelessWidget {
  final List<String> lines;
  const ToolLog(this.lines, {super.key});

  @override
  Widget build(BuildContext context) => Container(
    height: 200,
    margin: const EdgeInsets.only(top: 16),
    decoration: BoxDecoration(
      color: Grays.window,
      borderRadius: BorderRadius.circular(8),
    ),
    child: SelectionArea(
      child: ListView.builder(
        reverse: true,
        padding: const EdgeInsets.all(12),
        itemCount: lines.length,
        itemBuilder: (_, i) => Text(
          lines[lines.length - 1 - i],
          style: const TextStyle(
            fontFamily: 'Consolas',
            fontSize: 12,
            height: 1.45,
            color: Grays.faint,
          ),
        ),
      ),
    ),
  );
}
