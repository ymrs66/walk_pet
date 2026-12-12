import 'dart:math';

import 'package:sqflite/sqflite.dart';

import '../../domain/pets/growth.dart';
import '../../domain/pets/pet_care.dart';
import '../../domain/pets/satiety.dart';
import 'growth_ops.dart';

/// 育成枠・島への送り出し・お迎え（Phase 4n）の DB 操作。すべてトランザクションの中で呼ぶ
/// （判定と書き込みが同じトランザクションなので、連打・途中の終了でも枠を超えない）。
class PetCareOps {
  static Future<int> raising(DatabaseExecutor t) async =>
      (await t.rawQuery(
            'SELECT COUNT(*) AS n FROM pets WHERE free_since IS NULL',
          )).first['n']
          as int;

  static Future<PetGrowth?> _pet(Transaction t, String id) async {
    final rows = await t.query('pets', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : GrowthOps.fromRow(rows.first, today: '');
  }

  /// 島へ送り出す。できたら null。変えるのは `free_since` と満腹度だけ
  static Future<PetCareBlock?> sendToIsland(
    Transaction t,
    String petId,
    DateTime now,
  ) async {
    final pet = await _pet(t, petId);
    if (pet == null) return PetCareBlock.notFound;
    final block = PetCare.sendBlock(pet, await raising(t));
    if (block != null) return block;
    await _set(t, pet, now, freeSince: now.toUtc().toIso8601String());
    return null;
  }

  /// 育成中のなかまに迎える。できたら null。パートナーは変えない
  static Future<PetCareBlock?> welcomeBack(
    Transaction t,
    String petId,
    DateTime now,
  ) async {
    final pet = await _pet(t, petId);
    if (pet == null) return PetCareBlock.notFound;
    final block = PetCare.welcomeBlock(pet, await raising(t));
    if (block != null) return block;
    await _set(t, pet, now, freeSince: null);
    return null;
  }

  /// 満腹度は、送り出すとき・迎えるときのどちらも、はじめの値より低ければそこまで戻す
  static Future<void> _set(
    Transaction t,
    PetGrowth pet,
    DateTime now, {
    required String? freeSince,
  }) => t.update(
    'pets',
    {
      'free_since': freeSince,
      'satiety': max(Satiety.exactNow(pet, now), Satiety.initial.toDouble()),
      'satiety_at': now.toUtc().toIso8601String(),
      'updated_at': now.toIso8601String(),
    },
    where: 'id = ?',
    whereArgs: [pet.id],
  );
}
