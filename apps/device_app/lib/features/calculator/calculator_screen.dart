import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';

import '../../core/device_theme.dart';
import '../../core/secret_code.dart';
import 'calculator_engine.dart';

/// A normal, fully functional calculator. Typing the secret expression (or an
/// expression whose result equals it) and pressing `=` opens the vault.
class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});

  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  final CalculatorEngine _engine = CalculatorEngine();
  final FlutterSecureStorage _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  /// Cached SHA-256 hash of the secret code so pressing `=` never blocks on
  /// EncryptedSharedPreferences / Tink disk I/O.
  String? _cachedSecretHash;
  bool _secretLoaded = false;

  /// Raw keys typed since the last clear or new calculation, used for secret matching.
  String _raw = '';
  bool _justEvaluated = false;

  @override
  void initState() {
    super.initState();
    _preloadSecret();
  }

  Future<void> _preloadSecret() async {
    try {
      final stored = await _secure.read(key: SecretCode.storageKey);
      if (mounted) {
        _cachedSecretHash = stored;
        _secretLoaded = true;
      }
    } catch (_) {
      _secretLoaded = true;
    }
  }

  void _tap(String key, VoidCallback action) {
    if (key == '=') {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.selectionClick();
    }
    setState(action);
  }

  Future<void> _copyResult() async {
    final text = _engine.display;
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('تم نسخ النتيجة'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final displaySurface =
        isDark ? DevicePalette.darkSurface : DevicePalette.lightSurface;
    final displayBorder =
        isDark ? DevicePalette.darkBorder : DevicePalette.lightBorder;

    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 620;
            return Padding(
              padding: EdgeInsets.fromLTRB(
                14,
                compact ? 8 : 14,
                14,
                compact ? 10 : 16,
              ),
              child: Column(
                children: [
                  Expanded(
                    flex: compact ? 3 : 4,
                    child: Container(
                      width: double.infinity,
                      padding: EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: compact ? 14 : 22,
                      ),
                      decoration: BoxDecoration(
                        color: displaySurface,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(color: displayBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.05),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'STANDARD',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.1,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'نسخ النتيجة',
                                visualDensity: VisualDensity.compact,
                                onPressed: _copyResult,
                                icon: Icon(
                                  Icons.content_copy_rounded,
                                  size: 18,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onLongPress: _copyResult,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 140),
                                    child: Text(
                                      _engine.history.isEmpty ? '\u00A0' : _engine.history,
                                      key: ValueKey(_engine.history),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.end,
                                      style: theme.textTheme.titleMedium?.copyWith(
                                        color: theme.colorScheme.onSurfaceVariant,
                                        fontWeight: FontWeight.w500,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Semantics(
                                    liveRegion: true,
                                    label: 'Result ${_engine.display}',
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerRight,
                                      child: Text(
                                        _engine.display,
                                        key: const Key('calculator-display'),
                                        style: theme.textTheme.displayLarge?.copyWith(
                                          fontSize: compact ? 44 : 56,
                                          fontWeight: FontWeight.w400,
                                          letterSpacing: -1.5,
                                          color: _engine.isError
                                              ? DevicePalette.danger
                                              : theme.colorScheme.onSurface,
                                          fontFeatures: const [FontFeature.tabularFigures()],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 10 : 14),
                  Expanded(
                    flex: 6,
                    child: Column(
                      children: [
                        _row(['AC', '⌫', '%', '÷']),
                        _row(['7', '8', '9', '×']),
                        _row(['4', '5', '6', '−']),
                        _row(['1', '2', '3', '+']),
                        _row(['±', '0', '.', '=']),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _row(List<String> keys) {
    return Expanded(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final key in keys)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: _Key(
                  label: key,
                  onTap: () => _tap(key, () => _press(key)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _press(String key) {
    if (key == 'AC') {
      _engine.clear();
      _raw = '';
      _justEvaluated = false;
      return;
    }
    if (key == '⌫') {
      _engine.backspace();
      if (!_justEvaluated && _raw.isNotEmpty) {
        _raw = _raw.substring(0, _raw.length - 1);
      }
      return;
    }
    if (key == '%') {
      _engine.percent();
      _raw = '';
      _justEvaluated = false;
      return;
    }
    if (key == '±') {
      _engine.toggleSign();
      _raw = '';
      _justEvaluated = false;
      return;
    }
    if (key == '=') {
      final expression = _raw;
      _engine.equals();
      final result = _engine.display;
      _justEvaluated = true;
      _checkSecret(expression, result);
      return;
    }
    if (key == '.') {
      if (_justEvaluated) {
        _raw = '';
        _justEvaluated = false;
      }
      _engine.inputDecimal();
      _raw += '.';
      return;
    }
    if ('0123456789'.contains(key)) {
      if (_justEvaluated) {
        _raw = '';
        _justEvaluated = false;
      }
      _engine.inputDigit(key);
      _raw += key;
      return;
    }
    final op = switch (key) {
      '÷' => '÷',
      '×' => '×',
      '−' => '-',
      '+' => '+',
      _ => null,
    };
    if (op != null) {
      if (_justEvaluated) {
        _raw = _engine.display;
        _justEvaluated = false;
      }
      _engine.inputOperator(op);
      _raw += key;
    }
  }

  Future<void> _checkSecret(String expression, String result) async {
    try {
      var stored = _cachedSecretHash;
      if (!_secretLoaded || stored == null) {
        stored = await _secure.read(key: SecretCode.storageKey);
        _cachedSecretHash = stored;
        _secretLoaded = true;
      }
      if (stored == null || stored.isEmpty) return;
      final matched = SecretCode.matches(expression, stored) ||
          SecretCode.matches(result, stored);
      if (!matched) return;
      _engine.clear();
      _raw = '';
      _justEvaluated = false;
      if (!mounted) return;
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        router.go('/vault');
      }
    } catch (_) {
      // secure storage unavailable (e.g. widget tests) — ignore
    }
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  static const Map<String, String> _spoken = {
    'AC': 'clear',
    '⌫': 'backspace',
    '%': 'percent',
    '±': 'toggle sign',
    '÷': 'divide',
    '×': 'multiply',
    '−': 'minus',
    '+': 'plus',
    '=': 'equals',
    '.': 'decimal point',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isEquals = label == '=';
    final isOperator = const ['÷', '×', '−', '+'].contains(label);
    final isUtility = const ['AC', '⌫', '%'].contains(label);

    final Color background;
    final Color foreground;
    final Color borderColor;

    if (isEquals) {
      background = Colors.transparent;
      foreground = Colors.white;
      borderColor = Colors.transparent;
    } else if (isOperator) {
      background = isDark
          ? DevicePalette.darkKeyOperator
          : DevicePalette.lightKeyOperator;
      foreground = theme.colorScheme.primary;
      borderColor = theme.colorScheme.primary.withValues(alpha: isDark ? 0.28 : 0.2);
    } else if (isUtility) {
      background = isDark
          ? DevicePalette.darkKeyUtility
          : DevicePalette.lightKeyUtility;
      foreground = label == 'AC'
          ? DevicePalette.danger
          : theme.colorScheme.onSurface;
      borderColor = isDark ? DevicePalette.darkBorder : DevicePalette.lightBorder;
    } else {
      background = isDark
          ? DevicePalette.darkSurface
          : DevicePalette.lightSurface;
      foreground = theme.colorScheme.onSurface;
      borderColor = isDark ? DevicePalette.darkBorder : DevicePalette.lightBorder;
    }

    final decoration = isEquals
        ? BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [DevicePalette.accentLight, DevicePalette.accent],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: DevicePalette.accent.withValues(alpha: 0.34),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          )
        : BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor),
          );

    return Semantics(
      button: true,
      label: _spoken[label] ?? label,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: decoration,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: isOperator || isEquals ? 26 : 22,
                  fontWeight: isEquals || isOperator ? FontWeight.w700 : FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
