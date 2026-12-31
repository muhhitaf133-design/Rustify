import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../services/audio_handler.dart';
import '../services/storage_service.dart';

class EqualizerProvider extends ChangeNotifier {
  final AppAudioHandler audioHandler;
  final StorageService storage;

  bool _eqEnabled = false;
  bool _loudnessEnabled = false;
  double _loudnessGain = 0.0;
  String _selectedPreset = 'Flat';
  String _selectedEffect = 'None';

  double _minDb = -15.0;
  double _maxDb = 15.0;
  List<AndroidEqualizerBand> _bands = [];
  List<double> _bandGains = [0, 0, 0, 0, 0];
  bool _initialized = false;

  static const Map<String, List<double>> presets = {
    'Flat': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Bass Boost': [0.78, 0.45, 0.05, 0.0, 0.1],
    'Pop': [-0.1, 0.25, 0.42, 0.25, -0.1],
    'Rock': [0.45, 0.2, -0.15, 0.25, 0.5],
    'Dance': [0.55, 0.3, -0.05, 0.35, 0.45],
    'Electronic': [0.6, 0.2, -0.1, 0.3, 0.55],
    'Hip-Hop': [0.7, 0.4, 0.0, 0.15, 0.3],
    'Jazz': [0.25, 0.1, -0.1, 0.2, 0.35],
    'Vocal': [-0.25, 0.1, 0.55, 0.4, -0.15],
    'Loudness': [0.5, 0.25, 0.15, 0.3, 0.45],
  };

  static const Map<String, List<double>> effects = {
    'None': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Underwater': [0.55, 0.25, -0.45, -0.92, -1.0],
    'Lo-Fi': [-0.35, 0.35, 0.2, -0.55, -0.8],
    'Telephone': [-0.95, -0.35, 0.65, -0.55, -0.95],
    'Deep Bass': [0.95, 0.55, -0.15, -0.2, 0.0],
    'Crystal Air': [-0.15, 0.0, 0.15, 0.55, 0.85],
  };

  static const Map<String, String> effectDescriptions = {
    'None': 'Suara asli tanpa filter tambahan',
    'Underwater': 'Redam frekuensi tinggi, bass dalam seperti di bawah air',
    'Lo-Fi': 'Hangat, mid menonjol, treble lembut ala kaset',
    'Telephone': 'Fokus vokal tengah ala speaker radio/telepon',
    'Deep Bass': 'Sub-bass maksimal untuk headset dan speaker',
    'Crystal Air': 'Detail vokal & treble jernih',
  };

  EqualizerProvider({
    required this.audioHandler,
    required this.storage,
  });

  bool get eqEnabled => _eqEnabled;
  bool get loudnessEnabled => _loudnessEnabled;
  double get loudnessGain => _loudnessGain;
  String get selectedPreset => _selectedPreset;
  String get selectedEffect => _selectedEffect;
  double get minDb => _minDb;
  double get maxDb => _maxDb;
  List<AndroidEqualizerBand> get bands => _bands;
  List<double> get bandGains => List.unmodifiable(_bandGains);
  bool get isHardwareReady => _bands.isNotEmpty;

  Future<void> refreshHardwareBands() async {
    try {
      final params = await audioHandler.equalizer.parameters;
      _minDb = params.minDecibels;
      _maxDb = params.maxDecibels;
      _bands = params.bands;

      if (!_initialized) {
        _initialized = true;
        _eqEnabled =
            storage.settingsBox.get('eq_enabled', defaultValue: false) == true;
        _loudnessEnabled =
            storage.settingsBox.get('loudness_enabled', defaultValue: false) ==
                true;
        _loudnessGain =
            (storage.settingsBox.get('loudness_gain', defaultValue: 0.0) as num)
                .toDouble()
                .clamp(0.0, 0.8);
        _selectedPreset = storage.settingsBox
            .get('eq_preset', defaultValue: 'Flat')
            .toString();
        _selectedEffect = storage.settingsBox
            .get('eq_effect', defaultValue: 'None')
            .toString();

        final savedGains = storage.settingsBox.get('eq_gains');
        if (savedGains is List && savedGains.length == _bands.length) {
          _bandGains = savedGains.map((e) => (e as num).toDouble()).toList();
        } else {
          _bandGains = _bands.map((b) => b.gain).toList();
        }

        await audioHandler.equalizer.setEnabled(_eqEnabled);
        await audioHandler.loudnessEnhancer.setEnabled(_loudnessEnabled);
        await audioHandler.loudnessEnhancer.setTargetGain(_loudnessGain);
        for (int i = 0; i < _bands.length; i++) {
          await _bands[i].setGain(_bandGains[i].clamp(_minDb, _maxDb));
        }
      } else if (_bandGains.length != _bands.length) {
        _bandGains = _bands.map((b) => b.gain).toList();
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setEqEnabled(bool enabled) async {
    _eqEnabled = enabled;
    await storage.saveSetting('eq_enabled', enabled);
    try {
      await audioHandler.equalizer.setEnabled(enabled);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setLoudnessEnabled(bool enabled) async {
    _loudnessEnabled = enabled;
    await storage.saveSetting('loudness_enabled', enabled);
    try {
      await audioHandler.loudnessEnhancer.setEnabled(enabled);
      if (enabled && _loudnessGain <= 0.01) {
        _loudnessGain = 0.25;
        await storage.saveSetting('loudness_gain', _loudnessGain);
      }
      await audioHandler.loudnessEnhancer.setTargetGain(_loudnessGain);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setLoudnessGain(double gain) async {
    _loudnessGain = gain.clamp(0.0, 0.8);
    await storage.saveSetting('loudness_gain', _loudnessGain);
    try {
      await audioHandler.loudnessEnhancer.setTargetGain(_loudnessGain);
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setBandGain(int index, double gainDb) async {
    if (index < 0 || index >= _bandGains.length) return;
    final clamped = gainDb.clamp(_minDb, _maxDb);
    _bandGains[index] = clamped;
    _selectedPreset = 'Custom';
    _selectedEffect = 'None';

    if (!_eqEnabled) {
      await setEqEnabled(true);
    }
    if (index < _bands.length) {
      try {
        await _bands[index].setGain(clamped);
      } catch (_) {}
    }
    await _persistEq();
    notifyListeners();
  }

  Future<void> applyPreset(String presetName) async {
    final template = presets[presetName];
    if (template == null) return;
    _selectedPreset = presetName;
    _selectedEffect = 'None';
    await _applyNormalizedCurve(template, enableEq: presetName != 'Flat');
  }

  Future<void> applyEffect(String effectName) async {
    final template = effects[effectName];
    if (template == null) return;
    _selectedEffect = effectName;
    if (effectName == 'None') {
      await applyPreset(_selectedPreset == 'Custom' ? 'Flat' : _selectedPreset);
      return;
    }
    _selectedPreset = 'Effect';
    await _applyNormalizedCurve(template, enableEq: true);
  }

  Future<void> reset() async {
    _selectedPreset = 'Flat';
    _selectedEffect = 'None';
    await _applyNormalizedCurve(const [0, 0, 0, 0, 0], enableEq: _eqEnabled);
  }

  Future<void> _applyNormalizedCurve(
    List<double> template, {
    required bool enableEq,
  }) async {
    if (_bands.isEmpty) {
      await refreshHardwareBands();
    }

    final count = _bands.isNotEmpty ? _bands.length : _bandGains.length;
    final List<double> nextGains = [];
    final double span = (_maxDb - _minDb) / 2.0;

    for (int i = 0; i < count; i++) {
      final t = count <= 1 ? 0.0 : i / (count - 1);
      final pos = t * (template.length - 1);
      final lowIdx = pos.floor().clamp(0, template.length - 1);
      final highIdx = pos.ceil().clamp(0, template.length - 1);
      final frac = pos - lowIdx;
      final norm =
          template[lowIdx] + (template[highIdx] - template[lowIdx]) * frac;
      final db = (norm * span * 0.85).clamp(_minDb, _maxDb);
      nextGains.add(db);
    }

    _bandGains = nextGains;
    _eqEnabled = enableEq;
    try {
      await audioHandler.equalizer.setEnabled(enableEq);
      for (int i = 0; i < _bands.length && i < _bandGains.length; i++) {
        await _bands[i].setGain(_bandGains[i]);
      }
    } catch (_) {}

    await _persistEq();
    notifyListeners();
  }

  Future<void> _persistEq() async {
    await storage.saveSetting('eq_enabled', _eqEnabled);
    await storage.saveSetting('eq_preset', _selectedPreset);
    await storage.saveSetting('eq_effect', _selectedEffect);
    await storage.saveSetting('eq_gains', _bandGains);
  }

  String bandLabel(int index) {
    if (index < _bands.length) {
      final hz = _bands[index].centerFrequency;
      if (hz >= 1000) {
        return '${(hz / 1000).toStringAsFixed(1)}kHz';
      }
      return '${hz.round()}Hz';
    }
    const defaults = ['60Hz', '230Hz', '910Hz', '3.6kHz', '14kHz'];
    return index < defaults.length ? defaults[index] : 'B${index + 1}';
  }
}
