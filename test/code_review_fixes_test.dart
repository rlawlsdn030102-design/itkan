import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:my_fridge/design/ingredient_art_catalog.dart';
import 'package:my_fridge/models/assistant_command.dart';
import 'package:my_fridge/models/inventory.dart';
import 'package:my_fridge/models/recipe.dart';
import 'package:my_fridge/models/shopping.dart';
import 'package:my_fridge/services/ai_service.dart';
import 'package:my_fridge/services/assistant_service.dart';
import 'package:my_fridge/services/inventory_store.dart';
import 'package:my_fridge/services/receipt_privacy.dart';
import 'package:my_fridge/services/shopping_store.dart';

void main() {
  sqfliteFfiInit();

  group('Core models & inventory store fixes', () {
    test('exact decimal arithmetic avoids IEEE-754 drift', () {
      expect(addQuantities(0.1, 0.2), 0.3);
      expect(remainingQuantity(4.03, 2.01), 2.02);
      expect(convertQuantity(4030, 'g', 'kg'), 4.03);
      expect(convertQuantity(1.25, 'kg', 'g'), 1250);
      expect(convertQuantity(500, 'ml', 'L'), 0.5);
    });

    test('undoMany atomically reverses multi-step changes in LIFO order', () async {
      final store = InventoryStore(
        databaseFactory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await store.initialize();
      addTearDown(store.close);

      final tofu = store.activeBatches.firstWhere((b) => b.id == 'tofu');
      final egg = store.activeBatches.firstWhere((b) => b.id == 'egg');
      expect(tofu.quantity, 300);
      expect(egg.quantity, 6);

      await store.consume('tofu', 100, source: 'assistant');
      final change1 = store.history.first.id;
      await store.consume('egg', 2, source: 'assistant');
      final change2 = store.history.first.id;

      expect(store.activeBatches.firstWhere((b) => b.id == 'tofu').quantity, 200);
      expect(store.activeBatches.firstWhere((b) => b.id == 'egg').quantity, 4);

      await store.undoMany([change1, change2], expectedDemo: store.isDemo);

      expect(store.activeBatches.firstWhere((b) => b.id == 'tofu').quantity, 300);
      expect(store.activeBatches.firstWhere((b) => b.id == 'egg').quantity, 6);
      expect(
        store.history.where((h) => h.id == change1 || h.id == change2).every((h) => h.undone),
        isTrue,
      );
    });

    test('AssistantCommand.fromJson ignores null keys in suppliedFields and normalizes empties', () {
      final cmd = AssistantCommand.fromJson({
        'intent': 'recommend',
        'batchId': '  ',
        'storage': '',
        'unit': ' ',
        'preferences': null,
        'equipment': null,
        'servings': 2,
      });
      expect(cmd.batchId, isNull);
      expect(cmd.storage, isNull);
      expect(cmd.unit, isNull);
      expect(cmd.suppliedFields.contains('preferences'), isFalse);
      expect(cmd.suppliedFields.contains('equipment'), isFalse);
      expect(cmd.suppliedFields.contains('servings'), isTrue);
    });

    test('Recipe.fromJson rejects blank unit when quantity is given and handles malformed types', () {
      // 단위 없는 수량은 수량 미상으로 받아 자동 차감에 쓰이지 않게 함
      expect(
        RecipeIngredient.fromJson({'name': '두부', 'quantity': 100, 'unit': '   '}).quantity,
        isNull,
      );
      expect(
        () => Recipe.fromJson({
          'id': 123,
          'title': '두부조림',
          'ingredients': [],
          'steps': [],
        }),
        throwsFormatException,
      );
    });
  });

  group('Shopping store & receipt privacy fixes', () {
    test('shoppingKeyFor unifies 계란 and 달걀 and ShoppingStore deducts stock accurately', () async {
      SharedPreferences.setMockInitialValues({});
      expect(shoppingKeyFor('계란', '개'), shoppingKeyFor('달걀', '개'));

      final store = InventoryStore(
        databaseFactory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await store.initialize();
      addTearDown(store.close);

      final shopping = ShoppingStore(inventory: store);
      addTearDown(shopping.dispose);
      await shopping.initialize();

      // Demo inventory has 달걀 6개. Recipe needs 계란 10개 -> shortage 4개.
      final recipe = Recipe(
        id: 'egg-roll',
        title: '계란말이',
        minutes: 10,
        servings: 1,
        reason: '간단한 반찬',
        source: 'ai',
        generatedAt: DateTime(2026, 12, 4),
        ingredients: const [
          RecipeIngredient(name: '계란', quantity: 10, unit: '개'),
        ],
        steps: const ['계란을 풀어 부칩니다.'],
      );
      final preview = shopping.previewRecipeShopping(recipe);
      expect(preview.amounts.length, 1);
      expect(preview.amounts.first.quantity, 4);
    });

    test('redactReceipt preserves food product names while masking PII', () {
      const sample = '''
서울특별시 강남구 테헤란로 123
연락처 010-1234-5678
카드번호 1234-5678-9012-3456
8801007051234 비비고 왕교자 1kg 8,900
냉동 400g 5,000
우동 2개 4,200
봄동 1봉 2,500
코카콜라제로 500ml 1,800
''';
      final redacted = redactReceipt(sample);
      expect(redacted, contains('비비고 왕교자 1kg'));
      expect(redacted, contains('냉동 400g'));
      expect(redacted, contains('우동 2개'));
      expect(redacted, contains('봄동 1봉'));
      expect(redacted, contains('코카콜라제로 500ml'));
      expect(redacted, isNot(contains('010-1234-5678')));
      expect(redacted, isNot(contains('1234-5678-9012-3456')));
      expect(redacted, isNot(contains('테헤란로')));
    });
  });

  group('AI allergen, NLP, and art catalog fixes', () {
    test('hasDeclaredAllergen catches compound and derivative Korean allergen names', () {
      Recipe makeRecipe(List<String> names) => Recipe(
        id: 'r1',
        title: '테스트 요리',
        minutes: 10,
        servings: 1,
        reason: '테스트',
        source: 'ai',
        generatedAt: DateTime(2026, 12, 4),
        ingredients: names
            .map((n) => RecipeIngredient(name: n, quantity: 100, unit: 'g'))
            .toList(),
        steps: const ['조리합니다.'],
      );

      expect(AiService.hasDeclaredAllergen(makeRecipe(['저지방 우유']), ['우유']), isTrue);
      expect(AiService.hasDeclaredAllergen(makeRecipe(['체다치즈']), ['우유']), isTrue);
      expect(AiService.hasDeclaredAllergen(makeRecipe(['진간장']), ['대두']), isTrue);
      expect(AiService.hasDeclaredAllergen(makeRecipe(['박력밀가루']), ['밀']), isTrue);
      expect(AiService.hasDeclaredAllergen(makeRecipe(['당근']), ['우유']), isFalse);
    });

    test('AssistantService preserves protected Korean nouns and multi-step boundaries', () {
      final cucumber = AssistantService.parseLocal('오이 2개 추가');
      expect(cucumber.intent, AssistantIntent.create);
      expect(cucumber.item, '오이');
      expect(cucumber.quantity, 2);

      // "두부 먹고 싶은데 추천해줘" must not split into consume + recommend.
      expect(AssistantService.looksLikeMultiStep('두부 먹고 싶은데 추천해줘'), isFalse);

      // "망고" / "냉장고" must not be split on inner '고'.
      expect(AssistantService.looksLikeMultiStep('망고 1개 추가하고 냉장고 두부 100g 써줘'), isTrue);
    });

    test('IngredientArtCatalog distinguishes 서울우유 milk vs 서울우유 치즈 and standalone 특란', () {
      expect(IngredientArtCatalog.resolve('서울우유').key, 'milk');
      expect(IngredientArtCatalog.resolve('서울우유 저지방').key, 'milk');
      expect(IngredientArtCatalog.resolve('서울우유 치즈').key, 'category:유제품');
      expect(IngredientArtCatalog.resolve('특란').key, 'egg');
      expect(IngredientArtCatalog.resolve('대란').key, 'egg');
    });
  });
}
