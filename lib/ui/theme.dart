import 'package:material_ui/material_ui.dart';

enum Accent {
  purple('Purple', Color(0xFF8F63F4), Colors.white),
  blue('Blue', Color(0xFF3B8CFF), Colors.white),
  green('Green', Color(0xFF1ED760), Colors.black),
  red('Red', Color(0xFFF0434E), Colors.white);

  final String label;
  final Color color, onColor;
  const Accent(this.label, this.color, this.onColor);
}

/// Neutral grays, from the window background up to raised surfaces.
abstract final class Grays {
  static const window = Color(0xFF111112);
  static const panel = Color(0xFF1B1B1D);
  static const hover = Color(0xFF29292C);
  static const raised = Color(0xFF323236);
  static const selected = Color(0xFF45454C);
  static const selectedHover = Color(0xFF51515A);
  static const line = Color(0xFF3E3E43);
  static const faint = Color(0xFFA9A9B0);
  static const text = Color(0xFFF4F4F5);
}

const panelRadius = BorderRadius.all(Radius.circular(10));

/// Between the text in a row and the sides of the row, which can be seen while
/// the mouse is over it.
const rowPadding = EdgeInsets.symmetric(horizontal: 12);

/// Around the content of a dialog that has such rows. With [rowPadding] their
/// text is right below the title, and so is anything else that has it.
const rowsDialogPadding = EdgeInsets.fromLTRB(12, 16, 12, 24);

/// Rounds a row, and keeps what lights up apart from the rows next to it.
class _RowShape extends RoundedRectangleBorder {
  const _RowShape({super.borderRadius});

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      super.getOuterPath(
        EdgeInsets.symmetric(vertical: 1).deflateRect(rect),
        textDirection: textDirection,
      );
}

/// The hand over anything clickable, which Flutter only shows on the web.
const _hand = WidgetStateMouseCursor.clickable;

/// Lightens whatever is under the mouse. See-through, so that it shows on the
/// panels as well as on menus and dialogs, which are lighter.
const _hoverLight = Color(0x1CFFFFFF);
final _overlay = WidgetStateProperty.resolveWith(
  (s) => s.contains(WidgetState.pressed)
      ? const Color(0x33FFFFFF)
      : s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)
      ? const Color(0x24FFFFFF)
      : Colors.transparent,
);

ThemeData buildTheme(Accent accent) {
  final scheme = ColorScheme.dark(
    primary: accent.color,
    onPrimary: accent.onColor,
    secondary: accent.color,
    onSecondary: accent.onColor,
    surface: Grays.panel,
    onSurface: Grays.text,
    onSurfaceVariant: Grays.faint,
    surfaceContainerLow: Grays.panel,
    surfaceContainer: Grays.hover,
    surfaceContainerHigh: Grays.hover,
    surfaceContainerHighest: Grays.raised,
    secondaryContainer: Grays.raised,
    onSecondaryContainer: Grays.text,
    outline: Grays.line,
    outlineVariant: Grays.hover,
    error: const Color(0xFFFF7B72),
  );
  final base = ThemeData(
    colorScheme: scheme,
    splashFactory: NoSplash.splashFactory,
  );
  const pill = StadiumBorder();
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(8),
  );
  return base.copyWith(
    scaffoldBackgroundColor: Grays.window,
    hoverColor: _hoverLight,
    highlightColor: Colors.white10,
    textTheme: base.textTheme.copyWith(
      displaySmall: base.textTheme.displaySmall!.copyWith(
        fontSize: 34,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.8,
      ),
      headlineSmall: base.textTheme.headlineSmall!.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleLarge: base.textTheme.titleLarge!.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
      ),
      titleSmall: base.textTheme.titleSmall!.copyWith(
        fontWeight: FontWeight.w700,
        color: Grays.text,
      ),
      bodyLarge: base.textTheme.bodyLarge!.copyWith(
        fontSize: 14.5,
        letterSpacing: 0,
      ),
      bodyMedium: base.textTheme.bodyMedium!.copyWith(
        fontSize: 13,
        letterSpacing: 0,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        mouseCursor: _hand,
        overlayColor: _overlay,
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? Grays.line
              : s.contains(WidgetState.hovered) ||
                    s.contains(WidgetState.focused)
              ? Colors.white
              : Grays.faint,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        mouseCursor: _hand,
        overlayColor: _overlay,
        shape: const WidgetStatePropertyAll(pill),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        mouseCursor: _hand,
        overlayColor: _overlay,
        shape: const WidgetStatePropertyAll(pill),
        foregroundColor: const WidgetStatePropertyAll(Grays.text),
      ),
    ),
    segmentedButtonTheme: const SegmentedButtonThemeData(
      style: ButtonStyle(mouseCursor: _hand),
    ),
    switchTheme: SwitchThemeData(
      mouseCursor: _hand,
      // Under the mouse it would get the color of what is around it.
      thumbColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.selected) &&
                !s.contains(WidgetState.disabled)
            ? scheme.onPrimary
            : null,
      ),
    ),
    checkboxTheme: const CheckboxThemeData(mouseCursor: _hand),
    popupMenuTheme: PopupMenuThemeData(
      mouseCursor: _hand,
      color: Grays.hover,
      iconColor: Grays.faint,
      elevation: 12,
      shape: rounded,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      labelTextStyle: const WidgetStatePropertyAll(
        TextStyle(fontSize: 13.5, color: Grays.text),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: Grays.hover,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Grays.panel,
      dragHandleColor: Grays.line,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Grays.raised,
      contentTextStyle: const TextStyle(color: Grays.text),
      actionTextColor: scheme.primary,
      shape: rounded,
      behavior: SnackBarBehavior.floating,
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 500),
      textStyle: const TextStyle(color: Grays.text, fontSize: 12),
      decoration: BoxDecoration(
        color: Grays.raised,
        borderRadius: BorderRadius.circular(6),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Grays.window,
      indicatorColor: Colors.transparent,
      height: 60,
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          color: s.contains(WidgetState.selected) ? Colors.white : Grays.faint,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 11,
          color: s.contains(WidgetState.selected) ? Colors.white : Grays.faint,
        ),
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) =>
            s.contains(WidgetState.hovered) || s.contains(WidgetState.dragged)
            ? const Color(0x99FFFFFF)
            : const Color(0x44FFFFFF),
      ),
      radius: const Radius.circular(4),
    ),
    listTileTheme: const ListTileThemeData(
      shape: _RowShape(borderRadius: BorderRadius.all(Radius.circular(8))),
      mouseCursor: _hand,
    ),
  );
}

/// A thin progress line. The knob and accent color appear on hover, or always
/// on touch screens where there is no hovering.
class ThinSlider extends StatefulWidget {
  final double value, max;
  final ValueChanged<double>? onChanged, onChangeEnd;
  final String Function(double)? semantic;
  final bool alwaysShowThumb;
  const ThinSlider({
    super.key,
    required this.value,
    required this.max,
    this.onChanged,
    this.onChangeEnd,
    this.semantic,
    this.alwaysShowThumb = false,
  });

  @override
  State<ThinSlider> createState() => _ThinSliderState();
}

class _ThinSliderState extends State<ThinSlider> {
  bool _active = false;

  @override
  Widget build(BuildContext context) {
    final active = _active || widget.alwaysShowThumb;
    return MouseRegion(
      onEnter: (_) => setState(() => _active = true),
      onExit: (_) => setState(() => _active = false),
      child: SliderTheme(
        data: SliderThemeData(
          mouseCursor: _hand,
          trackHeight: 4,
          trackShape: const RoundedRectSliderTrackShape(),
          activeTrackColor: active
              ? Theme.of(context).colorScheme.primary
              : Colors.white,
          inactiveTrackColor: const Color(0xFF4A4A50),
          disabledInactiveTrackColor: Grays.hover,
          thumbColor: Colors.white,
          thumbShape: RoundSliderThumbShape(
            enabledThumbRadius: active ? 6 : 0,
            disabledThumbRadius: 0,
            elevation: 0,
            pressedElevation: 0,
          ),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
          overlayColor: Colors.transparent,
        ),
        child: Slider(
          value: widget.value,
          max: widget.max,
          onChanged: widget.onChanged,
          onChangeEnd: widget.onChangeEnd,
          semanticFormatterCallback: widget.semantic,
        ),
      ),
    );
  }
}

/// The round play button used for lists and playback.
class RoundPlayButton extends StatelessWidget {
  final double size;
  final bool playing, accent;
  final String tooltip;
  final VoidCallback? onPressed;
  const RoundPlayButton({
    super.key,
    required this.size,
    required this.tooltip,
    required this.onPressed,
    this.playing = false,
    this.accent = true,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final back = accent ? colors.primary : Colors.white;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: size * 0.6,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      style: ButtonStyle(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(CircleBorder()),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? Grays.raised
              : s.contains(WidgetState.hovered)
              ? Color.lerp(back, accent ? Colors.white : Colors.black, 0.12)
              : back,
        ),
        foregroundColor: WidgetStatePropertyAll(
          accent ? colors.onPrimary : Colors.black,
        ),
      ),
      icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
    );
  }
}
