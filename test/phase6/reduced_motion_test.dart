import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:walk_pet/presentation/widgets/reduced_motion.dart';

void main() {
  testWidgets('iPhone の「視差効果を減らす」も、動きを減らす設定として伝わる。途中で変えても反映する', (t) async {
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    late bool reduced;
    await t.pumpWidget(
      MaterialApp(
        builder: (_, child) => ReducedMotionScope(child: child!),
        home: Builder(
          builder: (c) {
            reduced = MediaQuery.of(c).disableAnimations;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(reduced, isFalse);
    for (final (features, want) in const [
      (FakeAccessibilityFeatures(reduceMotion: true), true),
      (FakeAccessibilityFeatures(), false),
      (FakeAccessibilityFeatures(disableAnimations: true), true),
    ]) {
      t.platformDispatcher.accessibilityFeaturesTestValue = features;
      await t.pump();
      expect(reduced, want);
    }
  });
}
