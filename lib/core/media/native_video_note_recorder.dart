import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../utils/logger.dart';
import 'mp4_edit_list.dart';

// #***! разрешения на камеру и микрофон
class VideoNoteAccess {
  const VideoNoteAccess({required this.camera, required this.microphone});

  static const denied = VideoNoteAccess(camera: false, microphone: false);

  final bool camera;
  final bool microphone;

  bool get granted => camera && microphone;
}

// #***! запись кружка целиком в нативе, превью текстурой
class NativeVideoNoteRecorder {
  static const _channel = MethodChannel('ru.komet.app/video_note');

  int? textureId;
  bool hasFlash = false;
  // #***! десктопа не касается
  bool get isAvailable => Platform.isAndroid || Platform.isIOS;

  Future<VideoNoteAccess> requestAccess() async {
    if (!isAvailable) return VideoNoteAccess.denied;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('permission');
      return VideoNoteAccess(
        camera: res?['camera'] as bool? ?? false,
        microphone: res?['microphone'] as bool? ?? false,
      );
    } catch (e) {
      logger.w('NativeVideoNoteRecorder.requestAccess: $e');
      return VideoNoteAccess.denied;
    }
  }

  // #***! инициализация камеры, textureId нужен виджету превью
  Future<bool> init({
    bool front = true,
    String? cameraId,
    int size = 480,
    int fps = 30,
  }) async {
    if (!isAvailable) return false;
    final res = await _channel.invokeMapMethod<String, dynamic>('init', {
      'front': front,
      'cameraId': ?cameraId,
      'size': size,
      'fps': fps,
    });
    textureId = res?['textureId'] as int?;
    hasFlash = res?['hasFlash'] as bool? ?? false;
    return textureId != null;
  }

  Future<bool> switchCamera() async {
    if (!isAvailable) return false;
    try {
      await _channel.invokeMethod('switch');
      return true;
    } catch (e) {
      logger.w('NativeVideoNoteRecorder.switchCamera: $e');
      return false;
    }
  }

  Future<bool> setTorch(bool on) async {
    if (!isAvailable || !hasFlash) return false;
    try {
      return await _channel.invokeMethod<bool>('torch', {'on': on}) ?? false;
    } catch (e) {
      logger.w('NativeVideoNoteRecorder.setTorch: $e');
      return false;
    }
  }

  // #***! запись без поддержки платформы это ошибка программиста, кидаем исключение
  Future<void> start() async {
    if (!isAvailable) {
      throw PlatformException(
        code: 'UNSUPPORTED',
        message: 'video notes are not supported on this platform',
      );
    }
    await _channel.invokeMethod('start');
  }

  Future<String?> stop() async {
    if (!isAvailable) return null;
    final path = await _channel.invokeMethod<String>('stop');
    if (path != null && Platform.isAndroid) await _dropEditLists(path);
    return path;
  }

  Future<double> amplitude() async {
    if (!isAvailable) return 0;
    try {
      final raw = await _channel.invokeMethod<num>('amplitude');
      if (raw == null) return 0;
      final db = Platform.isIOS
          ? raw.toDouble()
          : raw <= 0
          ? -160.0
          : 20 * math.log(raw / 32767) / math.ln10;
      return ((db + 45) / 45).clamp(0.0, 1.0);
    } catch (_) {
      return 0;
    }
  }

  Future<String?> merge(List<String> inputs, String output) async {
    if (!isAvailable) return null;
    final path = await _channel.invokeMethod<String>('merge', {
      'inputs': inputs,
      'output': output,
    });
    if (path != null && Platform.isAndroid) await _dropEditLists(path);
    return path;
  }

  Future<void> _dropEditLists(String path) async {
    try {
      final report = await Mp4EditList.strip(path);
      logger.i('Кружок записан: ${report ?? 'moov не найден'}');
    } catch (e) {
      logger.w('Кружок: не удалось убрать edit list: $e');
    }
  }

  Future<void> dispose() async {
    if (!isAvailable) return;
    try {
      await _channel.invokeMethod('dispose');
    } catch (_) {}
    textureId = null;
    hasFlash = false;
  }
}
