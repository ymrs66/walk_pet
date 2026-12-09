// ホーム画面の部品（Phase 1a 手順7で home_screen.dart から分割。表示・動作は変更なし）
import 'package:flutter/material.dart';
import '../../../data/models/pet.dart';
import '../../../domain/entities/pet_entity.dart';
import '../../../core/pet_stage_config.dart';
import '../../../core/pet_dialogue_resolver.dart';
import '../../../data/models/pet_emotion.dart';
import '../animated_pet.dart';

// =============================================================
// Pet Section — 進捗バー + ひとこと
// =============================================================

class PetSection extends StatelessWidget {
  final Pet pet;
  final PetEmotion emotion;
  final DialogueContext dialogueContext;

  /// 名前をタップしたとき（名前の変更。手順9）
  final VoidCallback? onRename;

  /// 目標到達の回数（増えるとペットが喜ぶ。手順10）
  final int celebrationCount;

  const PetSection({
    super.key,
    required this.pet,
    required this.emotion,
    this.dialogueContext = DialogueContext.normal,
    this.onRename,
    this.celebrationCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final expToNext = PetEntity.expToNextStage(pet);
    final progress = PetEntity.stageProgress(pet);
    final config = PetStageConfig.forStage(pet.stage);
    final isMaxStage = pet.stage == PetStage.stage3;

    final hitokoto = PetDialogueResolver.resolveForForm(
      pet.form,
      pet.stage,
      emotion,
      context: dialogueContext,
    );

    return Card(
      elevation: 2,
      color: _cardColorForStage(pet.stage),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            // ペットの大きさは画面の幅に合わせる（160〜200px。手順10）
            LayoutBuilder(
              builder: (context, constraints) => AnimatedPet(
                pet: pet,
                emotion: emotion,
                size: AnimatedPet.sizeFor(constraints.maxWidth),
                celebrationCount: celebrationCount,
              ),
            ),
            const SizedBox(height: 8),
            PetNameButton(name: pet.name, onTap: onRename),
            const SizedBox(height: 2),
            Text(
              pet.isTransformed ? '変身中：${pet.formLabel}' : config.label,
              style: TextStyle(fontSize: 15, color: Colors.grey.shade600),
            ),
            // 変身残り日数
            if (pet.isTransformed && pet.remainingFormDays != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.purple.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    pet.remainingFormDays! <= 0
                        ? '変身はまもなく終わります'
                        : '変身はあと${pet.remainingFormDays}日',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.purple.shade600,
                    ),
                  ),
                ),
              ),

            // ひとこと
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(180),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '「$hitokoto」',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.brown.shade600,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),

            const SizedBox(height: 16),

            // 進捗バー
            if (!isMaxStage) ...[
              Row(
                children: [
                  Text(config.label, style: const TextStyle(fontSize: 12)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: progress.clamp(0.0, 1.0),
                        minHeight: 10,
                        backgroundColor: Colors.grey.shade200,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    PetEntity.nextStageLabel(pet) ?? '',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'EXP ${pet.exp}  ・ 次のステージまで あと $expToNext',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.amber.shade50,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('⭐', style: TextStyle(fontSize: 16)),
                    const SizedBox(width: 6),
                    Text(
                      '最大成長！  EXP ${pet.exp}',
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.amber.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Stage別のカード背景色
  Color _cardColorForStage(PetStage stage) {
    switch (stage) {
      case PetStage.stage1:
        return const Color(0xFFFFF8E8); // あたたかい卵色
      case PetStage.stage2:
        return const Color(0xFFFFFDE7); // ひよこイエロー
      case PetStage.stage3:
        return const Color(0xFFF1F8E9); // おとなのグリーン
    }
  }
}

/// ペットの名前。タップで名前を変更できる（えんぴつのアイコンで編集できることを示す）。
///
/// 10文字の名前でも1行に収まるよう、入りきらないときは文字を縮小する。
class PetNameButton extends StatelessWidget {
  final String name;
  final VoidCallback? onTap;

  const PetNameButton({super.key, required this.name, this.onTap});

  @override
  Widget build(BuildContext context) {
    final text = Text(
      name,
      maxLines: 1,
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
    );
    if (onTap == null) return text;
    return Semantics(
      button: true,
      label: '名前を変更',
      child: InkWell(
        key: const Key('pet_name_button'),
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: text),
              ),
              const SizedBox(width: 4),
              Icon(Icons.edit, size: 18, color: Colors.grey.shade500),
            ],
          ),
        ),
      ),
    );
  }
}
