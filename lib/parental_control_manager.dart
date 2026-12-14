import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PinDialogMode {
  verify, // Provjera postojećeg PIN-a za otključavanje
  setup,  // Postavljanje novog PIN-a (unos + potvrda)
}

class ParentalControlManager extends ChangeNotifier {
  static const String _pinHashKey = 'parental_pin_hash_v1';
  static const String _lockedLiveKey = 'parental_locked_live_categories';
  static const String _lockedVodKey = 'parental_locked_vod_categories';
  static const String _salt = 'iptv_tv_parental_salt_2026';

  String? _pinHash;
  Set<String> _lockedLiveCategories = {};
  Set<String> _lockedVodCategories = {};
  bool _isSessionUnlocked = false;

  bool get isPinConfigured => _pinHash != null && _pinHash!.isNotEmpty;
  bool get isSessionUnlocked => _isSessionUnlocked;
  Set<String> get lockedLiveCategories => _lockedLiveCategories;
  Set<String> get lockedVodCategories => _lockedVodCategories;

  bool get hasAnyLockedCategory =>
      _lockedLiveCategories.isNotEmpty || _lockedVodCategories.isNotEmpty;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _pinHash = prefs.getString(_pinHashKey);
    _lockedLiveCategories =
        (prefs.getStringList(_lockedLiveKey) ?? []).toSet();
    _lockedVodCategories =
        (prefs.getStringList(_lockedVodKey) ?? []).toSet();
    _isSessionUnlocked = false;
    notifyListeners();
  }

  /// Jednosmjerni FNV-1a hash sa soli kako se PIN ne bi čuvao u čistom tekstu
  String _hashPin(String rawPin) {
    final bytes = utf8.encode('$_salt:${rawPin.trim()}');
    int hash = 0x811c9dc5;
    for (final b in bytes) {
      hash ^= b;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  bool checkPin(String inputPin) {
    if (!isPinConfigured) return true;
    return _hashPin(inputPin) == _pinHash;
  }

  Future<void> setNewPin(String newPin) async {
    _pinHash = _hashPin(newPin);
    _isSessionUnlocked = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pinHashKey, _pinHash!);
  }

  Future<void> removePinAndLocks() async {
    _pinHash = null;
    _lockedLiveCategories.clear();
    _lockedVodCategories.clear();
    _isSessionUnlocked = false;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pinHashKey);
    await prefs.remove(_lockedLiveKey);
    await prefs.remove(_lockedVodKey);
  }

  /// Ponovo zaključava sve zaštićene kategorije
  void lockSession() {
    if (!_isSessionUnlocked) return;
    _isSessionUnlocked = false;
    notifyListeners();
  }

  bool isLiveCategoryLocked(String categoryName) {
    if (!isPinConfigured) return false;
    return _lockedLiveCategories.contains(categoryName.trim());
  }

  bool isVodCategoryLocked(String categoryId) {
    if (!isPinConfigured) return false;
    return _lockedVodCategories.contains(categoryId.trim());
  }

  /// Vraća true ako je sadržaj kategorije trenutno skriven/zaključan
  bool isLiveContentRestricted(String categoryName) {
    return isLiveCategoryLocked(categoryName) && !_isSessionUnlocked;
  }

  bool isVodContentRestricted(String categoryId) {
    return isVodCategoryLocked(categoryId) && !_isSessionUnlocked;
  }

  Future<void> toggleLiveCategoryLock(String categoryName) async {
    final clean = categoryName.trim();
    if (_lockedLiveCategories.contains(clean)) {
      _lockedLiveCategories.remove(clean);
    } else {
      _lockedLiveCategories.add(clean);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_lockedLiveKey, _lockedLiveCategories.toList());
  }

  Future<void> toggleVodCategoryLock(String categoryId) async {
    final clean = categoryId.trim();
    if (_lockedVodCategories.contains(clean)) {
      _lockedVodCategories.remove(clean);
    } else {
      _lockedVodCategories.add(clean);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_lockedVodKey, _lockedVodCategories.toList());
  }

  /// Osigurava da postoji PIN (pokreće kreiranje ako još nije postavljen)
  Future<bool> ensurePinSetup(BuildContext context) async {
    if (isPinConfigured) return true;

    final createdPin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const TvPinPadDialog(
        mode: PinDialogMode.setup,
        title: 'Postavite roditeljski PIN',
        subtitle: 'Unesite 4-znamenkasti PIN za zaključavanje kategorija',
      ),
    );

    if (createdPin != null && createdPin.length == 4) {
      await setNewPin(createdPin);
      return true;
    }
    return false;
  }

  /// Traži unos PIN-a i otključava sesiju ako je PIN ispravan
  Future<bool> requestUnlock(
    BuildContext context, {
    String? categoryLabel,
  }) async {
    if (!isPinConfigured || _isSessionUnlocked) return true;

    final verifiedPin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TvPinPadDialog(
        mode: PinDialogMode.verify,
        title: 'Zaključana kategorija',
        subtitle: categoryLabel != null
            ? 'Unesite PIN za pristup grupi "$categoryLabel"'
            : 'Unesite 4-znamenkasti roditeljski PIN',
        validator: checkPin,
      ),
    );

    if (verifiedPin != null) {
      _isSessionUnlocked = true;
      notifyListeners();
      return true;
    }
    return false;
  }
}

/// D-pad numerička tastatura (0–9) za unos 4-znamenkastog PIN-a na Android TV-u
class TvPinPadDialog extends StatefulWidget {
  final PinDialogMode mode;
  final String title;
  final String subtitle;
  final bool Function(String pin)? validator;

  const TvPinPadDialog({
    super.key,
    required this.mode,
    required this.title,
    required this.subtitle,
    this.validator,
  });

  @override
  State<TvPinPadDialog> createState() => _TvPinPadDialogState();
}

class _TvPinPadDialogState extends State<TvPinPadDialog> {
  String _enteredPin = '';
  String? _firstSetupPin;
  String? _errorMessage;

  void _appendDigit(String digit) {
    if (_enteredPin.length >= 4) return;

    setState(() {
      _enteredPin += digit;
      _errorMessage = null;
    });

    if (_enteredPin.length == 4) {
      Future.delayed(const Duration(milliseconds: 120), _handleCompletePin);
    }
  }

  void _removeLastDigit() {
    if (_enteredPin.isEmpty) return;
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _errorMessage = null;
    });
  }

  void _handleCompletePin() {
    if (!mounted) return;

    if (widget.mode == PinDialogMode.verify) {
      final isValid = widget.validator?.call(_enteredPin) ?? false;
      if (isValid) {
        Navigator.of(context).pop(_enteredPin);
      } else {
        setState(() {
          _enteredPin = '';
          _errorMessage = 'Pogrešan PIN. Pokušajte ponovo.';
        });
      }
    } else {
      if (_firstSetupPin == null) {
        setState(() {
          _firstSetupPin = _enteredPin;
          _enteredPin = '';
          _errorMessage = null;
        });
      } else if (_firstSetupPin == _enteredPin) {
        Navigator.of(context).pop(_enteredPin);
      } else {
        setState(() {
          _firstSetupPin = null;
          _enteredPin = '';
          _errorMessage = 'PIN kodovi se ne podudaraju. Unesite ponovo.';
        });
      }
    }
  }

  KeyEventResult _handlePhysicalNumberKeys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final digitMap = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.digit0: '0',
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.digit1: '1',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.digit2: '2',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.digit3: '3',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.digit4: '4',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.digit5: '5',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.digit6: '6',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.digit7: '7',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.digit8: '8',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.digit9: '9',
      LogicalKeyboardKey.numpad9: '9',
    };

    if (digitMap.containsKey(key)) {
      _appendDigit(digitMap[key]!);
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      _removeLastDigit();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isConfirmStep =
        widget.mode == PinDialogMode.setup && _firstSetupPin != null;

    return Dialog(
      backgroundColor: const Color(0xFF161920),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Colors.white12),
      ),
      child: Focus(
        onKeyEvent: _handlePhysicalNumberKeys,
        child: Container(
          width: 400,
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, color: Colors.blueAccent, size: 34),
              const SizedBox(height: 10),
              Text(
                isConfirmStep ? 'Potvrdite novi PIN' : widget.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isConfirmStep
                    ? 'Unesite isti 4-znamenkasti PIN još jednom'
                    : widget.subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 14, color: Colors.white60),
              ),
              const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (index) {
                  final filled = index < _enteredPin.length;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled ? Colors.blueAccent : Colors.transparent,
                      border: Border.all(
                        color: filled ? Colors.blueAccent : Colors.white38,
                        width: 2.5,
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 22,
                child: _errorMessage != null
                    ? Text(
                        _errorMessage!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 10),
              _buildKeypadRow(['1', '2', '3'], autofocusFirst: true),
              const SizedBox(height: 10),
              _buildKeypadRow(['4', '5', '6']),
              const SizedBox(height: 10),
              _buildKeypadRow(['7', '8', '9']),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _PinKeyButton(
                      label: 'Obriši',
                      icon: Icons.backspace_outlined,
                      onPressed: _removeLastDigit,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PinKeyButton(
                      label: '0',
                      onPressed: () => _appendDigit('0'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _PinKeyButton(
                      label: 'Odustani',
                      onPressed: () => Navigator.of(context).pop(null),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKeypadRow(List<String> digits, {bool autofocusFirst = false}) {
    return Row(
      children: [
        for (int i = 0; i < digits.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(
            child: _PinKeyButton(
              autofocus: autofocusFirst && i == 0,
              label: digits[i],
              onPressed: () => _appendDigit(digits[i]),
            ),
          ),
        ],
      ],
    );
  }
}

class _PinKeyButton extends StatefulWidget {
  final bool autofocus;
  final String label;
  final IconData? icon;
  final VoidCallback onPressed;

  const _PinKeyButton({
    this.autofocus = false,
    required this.label,
    this.icon,
    required this.onPressed,
  });

  @override
  State<_PinKeyButton> createState() => _PinKeyButtonState();
}

class _PinKeyButtonState extends State<_PinKeyButton> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowFocusHighlight: (focused) => setState(() => _isFocused = focused),
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: Container(
          height: 50,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _isFocused
                ? Colors.blueAccent.withValues(alpha: 0.45)
                : Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _isFocused ? Colors.white : Colors.transparent,
              width: 2.2,
            ),
          ),
          child: widget.icon != null
              ? Icon(widget.icon, size: 20, color: Colors.white)
              : Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: widget.label.length > 2 ? 14 : 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
        ),
      ),
    );
  }
}
