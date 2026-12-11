import 'package:flutter/material.dart';

class AvatarPalette {
  static const List<(Color, Color)> gradients = [
    (Color(0xFF998DFD), Color(0xFF6746ED)),
    (Color(0xFFFA80B9), Color(0xFFE74AA6)),
    (Color(0xFF1CD4E2), Color(0xFF27A6C8)),
    (Color(0xFF76BAFE), Color(0xFF4389EE)),
    (Color(0xFFFFB766), Color(0xFFF5862C)),
    (Color(0xFF7DDB86), Color(0xFF3FB35E)),
    (Color(0xFFFF8E86), Color(0xFFEC5A5F)),
  ];

  static const Color letterColor = Colors.white;

  static int chatColorId({
    required int chatId,
    required String? chatType,
    required int myId,
  }) =>
      chatType == 'DIALOG' && chatId != 0 && myId != 0 ? chatId ^ myId : chatId;

  static int indexFor(int? id, String name) {
    final key = (id != null && id != 0) ? id : _stableHash(name);
    return key.abs() % gradients.length;
  }

  static LinearGradient gradientFor(int? id, String name) {
    final (top, bottom) = gradients[indexFor(id, name)];
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [top, bottom],
    );
  }

  static Color colorFor(int? id, String name) {
    final (top, bottom) = gradients[indexFor(id, name)];
    return Color.lerp(top, bottom, 0.5)!;
  }

  static String letterOf(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.characters.first.toUpperCase();
  }

  static int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }
}

class LetterAvatar extends StatelessWidget {
  const LetterAvatar({
    super.key,
    required this.name,
    required this.size,
    this.colorId,
    this.fontSize,
    this.fontWeight = FontWeight.w600,
    this.fontFamily,
    this.circle = true,
  });

  final String name;
  final double size;
  final int? colorId;
  final double? fontSize;
  final FontWeight fontWeight;
  final String? fontFamily;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: LetterAvatarFill(
        name: name,
        colorId: colorId,
        fontSize: fontSize ?? size * 0.4,
        fontWeight: fontWeight,
        fontFamily: fontFamily,
        circle: circle,
      ),
    );
  }
}

class LetterAvatarFill extends StatelessWidget {
  const LetterAvatarFill({
    super.key,
    required this.name,
    required this.fontSize,
    this.colorId,
    this.fontWeight = FontWeight.w600,
    this.fontFamily,
    this.circle = false,
  });

  final String name;
  final double fontSize;
  final int? colorId;
  final FontWeight fontWeight;
  final String? fontFamily;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        gradient: AvatarPalette.gradientFor(colorId, name),
      ),
      child: Center(
        child: Text(
          AvatarPalette.letterOf(name),
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: AvatarPalette.letterColor,
            fontSize: fontSize,
            fontWeight: fontWeight,
            fontFamily: fontFamily,
            height: 1,
          ),
        ),
      ),
    );
  }
}
