import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komet/core/config/app_message_gradient.dart';
import 'package:komet/frontend/widgets/message_gradient.dart';

const _colors = MessageGradientColors(
  top: Color(0xFFFF0000),
  bottom: Color(0xFF0000FF),
);

const double _frameHeight = 200;
const double _bubbleHeight = 10;

Widget _bubble() => const MessageGradientBackground(
  colors: _colors,
  child: SizedBox(width: 40, height: _bubbleHeight),
);

Widget _framed(GlobalKey boundary, Widget child) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: RepaintBoundary(
      key: boundary,
      child: SizedBox(
        width: 40,
        height: _frameHeight,
        child: MessageGradientFrame(child: child),
      ),
    ),
  ),
);

Future<Color> _pixel(WidgetTester tester, GlobalKey boundary, double y) async {
  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final bytes = await tester.runAsync(() async {
    final image = await render.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!;
  });
  final i = (y.round() * 40 + 20) * 4;
  return Color.fromARGB(
    bytes!.getUint8(i + 3),
    bytes.getUint8(i),
    bytes.getUint8(i + 1),
    bytes.getUint8(i + 2),
  );
}

double _redShare(Color c) => c.r / (c.r + c.b);

double _expectedRedShare(double y) => 1 - y / _frameHeight;

void main() {
  group('MessageGradientColors', () {
    test('light colors get dark text, saturated ones light text', () {
      const light = MessageGradientColors(
        top: Color(0xFFFFF59D),
        bottom: Color(0xFFE0F7FA),
      );
      expect(light.textColor, MessageGradientColors.darkText);
      expect(
        MessageGradientColors.defaults.textColor,
        MessageGradientColors.lightText,
      );
    });

    test('a light bottom color alone asks for dark text', () {
      const colors = MessageGradientColors(
        top: Color(0xFF1A237E),
        bottom: Color(0xFFFFFFFF),
      );
      expect(colors.usesDarkText, isTrue);
    });

    test('the scheme takes the average as the bubble color', () {
      final scheme = _colors.applyTo(const ColorScheme.light());
      expect(scheme.primaryContainer, _colors.average);
      expect(scheme.onPrimaryContainer, _colors.textColor);
    });
  });

  group('MessageGradientBackground', () {
    testWidgets('each bubble paints the slice of its place in the frame', (
      tester,
    ) async {
      final boundary = GlobalKey();
      await tester.pumpWidget(
        _framed(
          boundary,
          Column(children: [_bubble(), const Spacer(), _bubble()]),
        ),
      );

      final top = await _pixel(tester, boundary, 5);
      final bottom = await _pixel(tester, boundary, _frameHeight - 5);
      expect(_redShare(top), closeTo(_expectedRedShare(5), 0.05));
      expect(
        _redShare(bottom),
        closeTo(_expectedRedShare(_frameHeight - 5), 0.05),
      );
    });

    testWidgets('scrolling recolors bubbles kept in repaint boundaries', (
      tester,
    ) async {
      final boundary = GlobalKey();
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _framed(
          boundary,
          ListView.builder(
            controller: controller,
            itemCount: 60,
            itemExtent: 20,
            itemBuilder: (context, index) =>
                Align(alignment: Alignment.topLeft, child: _bubble()),
          ),
        ),
      );

      controller.jumpTo(100);
      await tester.pump();

      final pixel = await _pixel(tester, boundary, 5);
      expect(_redShare(pixel), closeTo(_expectedRedShare(5), 0.05));
    });

    testWidgets('a bubble moved without repainting catches up a frame later', (
      tester,
    ) async {
      final boundary = GlobalKey();
      final shift = ValueNotifier<double>(0);
      addTearDown(shift.dispose);
      await tester.pumpWidget(
        _framed(
          boundary,
          ValueListenableBuilder<double>(
            valueListenable: shift,
            builder: (context, dy, child) =>
                Transform.translate(offset: Offset(0, dy), child: child),
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(child: _bubble()),
            ),
          ),
        ),
      );

      shift.value = 150;
      await tester.pump();
      await tester.pump();

      final pixel = await _pixel(tester, boundary, 155);
      expect(_redShare(pixel), closeTo(_expectedRedShare(155), 0.05));
    });

    testWidgets('bubbles stop checking their place once they settle', (
      tester,
    ) async {
      final boundary = GlobalKey();
      await tester.pumpWidget(_framed(boundary, _bubble()));
      expect(debugWatchedMessageGradients, 1);

      for (var i = 0; i < 25; i++) {
        tester.binding.scheduleFrame();
        await tester.pump();
      }
      expect(debugWatchedMessageGradients, 0);
    });

    testWidgets('a settled bubble moved by a rebuild catches up', (
      tester,
    ) async {
      final boundary = GlobalKey();
      final shift = ValueNotifier<double>(0);
      addTearDown(shift.dispose);
      await tester.pumpWidget(
        _framed(
          boundary,
          ValueListenableBuilder<double>(
            valueListenable: shift,
            builder: (context, dy, _) => Transform.translate(
              offset: Offset(0, dy),
              child: Align(
                alignment: Alignment.topLeft,
                child: RepaintBoundary(
                  child: MessageGradientBackground(
                    colors: _colors,
                    child: SizedBox(
                      key: ValueKey(dy),
                      width: 40,
                      height: _bubbleHeight,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 25; i++) {
        tester.binding.scheduleFrame();
        await tester.pump();
      }
      expect(debugWatchedMessageGradients, 0);

      shift.value = 150;
      await tester.pump();
      await tester.pump();

      final pixel = await _pixel(tester, boundary, 155);
      expect(_redShare(pixel), closeTo(_expectedRedShare(155), 0.05));
    });
  });
}
