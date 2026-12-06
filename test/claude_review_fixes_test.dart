import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_fridge/models/inventory.dart';
import 'package:my_fridge/models/recipe.dart';
import 'package:my_fridge/screens/order_import_screen.dart';
import 'package:my_fridge/screens/recipe_screen.dart';
import 'package:my_fridge/services/ai_service.dart';
import 'package:my_fridge/models/assistant_command.dart';
import 'package:my_fridge/services/assistant_service.dart';
import 'package:my_fridge/services/household_service.dart';
import 'package:my_fridge/services/intake_ai_service.dart';
import 'package:my_fridge/services/receipt_privacy.dart';
import 'package:my_fridge/widgets/common.dart';
import 'package:my_fridge/services/inventory_store.dart';
import 'package:my_fridge/services/shopping_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _UsageStore extends InventoryStore {
  _UsageStore(this.saved);
  Map<String, dynamic> saved;
  @override
  Map<String, dynamic>? get cookingSession => saved;
  @override
  List<InventoryBatch> get batches => demoInventory(DateTime.now());
  @override
  Future<void> saveCookingSessionIfCurrent(
    Map<String, dynamic> next, {
    required String? expectedSessionId,
  }) async => saveCookingSession(next);
  @override
  Future<void> saveCookingSession(Map<String, dynamic>? session) async {
    saved = Map<String, dynamic>.from(session!);
    notifyListeners();
  }
}

class _SnapshotStore extends InventoryStore {
  _SnapshotStore(this.rows);
  final List<InventoryBatch> rows;
  @override
  bool get isInitialized => true;
  @override
  List<InventoryBatch> get activeBatches => rows;
}

class _HistoryStore extends _SnapshotStore {
  _HistoryStore() : super([]);
  @override
  List<InventoryChange> get history => [
    InventoryChange(
      id: 'c1',
      label: '입고',
      createdAt: DateTime(2026, 12, 6),
      before: const [],
      after: const [],
      action: 'add',
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  for (final input in ['NaN', 'Infinity', '1e309', '-1']) {
    testWidgets('usage preview survives invalid amount "$input"', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('flutter_tts'),
            (call) async =>
                call.method == 'getDefaultEngine' ? 'test-engine' : 1,
          );
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final recipe = AiService.demoRecipes.first;
      final store = _UsageStore({
        'id': 'session',
        'recipeId': recipe.id,
        'recipe': recipe.toJson(),
        'step': recipe.steps.length - 1,
        'status': 'awaitingUsage',
        'usageApplied': false,
      });
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: RecipeScreen(recipe: recipe, store: store, autoResume: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('사용량 확인'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, input);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('사이로 입력해주세요'), findsOneWidget);
    });
  }

  group('shopping undo chain', () {
    late InventoryStore stock;
    late ShoppingStore shopping;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      stock = InventoryStore(
        databaseFactory: databaseFactoryFfi,
        databasePath: inMemoryDatabasePath,
      );
      await stock.initialize();
      await stock.setDemoMode(false);
      shopping = ShoppingStore(inventory: stock);
      await shopping.initialize();
    });
    tearDown(() async {
      shopping.dispose();
      await stock.close();
      stock.dispose();
    });

    test('plan undo reverts every chained shopping change', () async {
      await shopping.addManual('대파', quantity: 1, unit: '개');
      shopping.beginUndoChain();
      try {
        await shopping.addManual('양파', quantity: 1, unit: '개');
        await shopping.addManual('당근', quantity: 2, unit: '개');
      } finally {
        shopping.endUndoChain();
      }
      expect(shopping.items.map((i) => i.name), containsAll(['양파', '당근']));
      await shopping.undoLast();
      // 계획 이전에 담은 대파만 남아야 함
      expect(shopping.items.map((i) => i.name).toList(), ['대파']);
    });

    test('without a chain undo still reverts only the last change', () async {
      await shopping.addManual('양파', quantity: 1, unit: '개');
      await shopping.addManual('당근', quantity: 2, unit: '개');
      await shopping.undoLast();
      expect(shopping.items.map((i) => i.name).toList(), ['양파']);
    });

    test('a change after the chain ends starts a new undo unit', () async {
      shopping.beginUndoChain();
      await shopping.addManual('양파', quantity: 1, unit: '개');
      shopping.endUndoChain();
      await shopping.addManual('당근', quantity: 2, unit: '개');
      await shopping.undoLast();
      expect(shopping.items.map((i) => i.name).toList(), ['양파']);
    });
  });

  test('barcode line masks other long numbers on the same line', () {
    final out = redactReceipt('두부 8801234567893 1234567890123456');
    expect(out, isNot(contains('1234567890123456')));
    expect(out, isNot(contains('8801234567893')));
    expect(out.trim(), '두부');
  });

  test('one malformed AI recipe does not discard valid ones', () async {
    final good = AiService.demoRecipes.first.toJson();
    final service = AiService(
      baseUrl: 'https://example.invalid/ai',
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'recipes': [
                good,
                {...good, 'title': '깨진 레시피', 'steps': <String>[]},
              ],
            }),
          ),
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final result = await service.recommend([]);
    expect(result.map((r) => r.title), [good['title']]);
  });

  test('intake keeps valid candidates and flags renamed items', () {
    final result = IntakeAiService.decode({
      'candidates': [
        {'name': '', 'quantity': 1, 'unit': '팩', 'evidence': '두부 1팩'},
        {'name': '땅콩', 'quantity': 1, 'unit': '팩', 'evidence': '두부 1팩'},
        {'name': '우유', 'quantity': 1, 'unit': '개', 'evidence': '우유 1개'},
      ],
    }, '두부 1팩\n우유 1개');
    expect(result.map((c) => c.batch.name), ['땅콩', '우유']);
    expect(result.first.needsQuantityReview, isTrue);
    expect(result.last.needsQuantityReview, isFalse);
  });

  test('partial order admission has no float residue', () {
    final order = OrderPreview(
      id: 'o1',
      source: 'test',
      status: 'partial',
      lines: [
        OrderLine(id: 'l1', name: '감자', unit: 'kg', ordered: 1, received: 0.8),
      ],
    );
    InventoryChange add(double q, String id) => InventoryChange(
      id: id,
      label: '주문 입고',
      createdAt: DateTime(2026, 12, 1),
      before: const [],
      after: [
        InventoryBatch(
          id: id,
          ingredientId: 'order:o1:l1',
          name: '감자',
          quantity: q,
          unit: 'kg',
        ),
      ],
      action: 'add',
      source: 'order',
    );
    final history = [add(0.1, 'a'), add(0.7, 'b')];
    expect(buildOrderAdmission(order, history), isEmpty);
  });

  test('snapshot rejects impossible calendar dates', () {
    final store = _SnapshotStore([
      InventoryBatch(
        id: 'tofu',
        name: '두부',
        quantity: 1,
        unit: '개',
        expiryDate: DateTime(2026, 2, 28),
        expiryStatus: ExpiryStatus.actual,
      ),
    ]);
    addTearDown(store.dispose);
    final sharing = HouseholdService(store);
    final text = sharing.exportSnapshot().replaceAll('2026-02-28', '2026-02-31');
    expect(() => sharing.preview(text), throwsFormatException);
  });

  test('plan step title shows the executed quantity, not the AI title', () async {
    SharedPreferences.setMockInitialValues({});
    final store = InventoryStore(
      databaseFactory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    await store.initialize();
    addTearDown(() async {
      await store.close();
      store.dispose();
    });
    final service = AssistantService(
      store: store,
      memory: AssistantMemory(),
      ai: AiService(
        baseUrl: 'https://example.invalid/ai',
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'summary': '두부를 쓰고 요리를 추천해요.',
                'plan': [
                  {
                    'title': '두부 100g 사용 처리',
                    'reason': '',
                    'command': {
                      'intent': 'consume',
                      'item': '두부',
                      'quantity': 200,
                      'unit': 'g',
                    },
                  },
                  {
                    'title': '남은 재료 15분 요리 추천',
                    'reason': '',
                    'command': {'intent': 'recommend', 'maxMinutes': 15},
                  },
                ],
              }),
            ),
            200,
          ),
        ),
      ),
    );
    addTearDown(service.dispose);
    final plan = await service.planMultiStep(
      '두부 200g 사용하고 남은 재료로 15분 요리 추천해줘',
      useAi: true,
    );
    expect(plan!.steps.first.title, '두부 200g 사용 처리');
    expect(plan.steps.last.title, '남은 재료 15분 요리 추천');
  });

  test('plan adds the shopping step when AI drops a requested one', () async {
    SharedPreferences.setMockInitialValues({});
    final store = InventoryStore(
      databaseFactory: databaseFactoryFfi,
      databasePath: inMemoryDatabasePath,
    );
    await store.initialize();
    addTearDown(() async {
      await store.close();
      store.dispose();
    });
    final service = AssistantService(
      store: store,
      memory: AssistantMemory(),
      ai: AiService(
        baseUrl: 'https://example.invalid/ai',
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'summary': '두부를 쓰고 요리를 추천해요.',
                'plan': [
                  {
                    'title': '두부 100g 사용 처리',
                    'reason': '',
                    'command': {
                      'intent': 'consume',
                      'item': '두부',
                      'quantity': 100,
                      'unit': 'g',
                    },
                  },
                  {
                    'title': '15분 요리 추천',
                    'reason': '',
                    'command': {'intent': 'recommend', 'maxMinutes': 15},
                  },
                ],
              }),
            ),
            200,
          ),
        ),
      ),
    );
    addTearDown(service.dispose);
    final plan = await service.planMultiStep(
      '두부 100g 썼고 남은 재료로 15분 안에 요리 추천해주고 없는 재료 장보기에 담아줘',
      useAi: true,
    );
    expect(plan!.steps.map((s) => s.command.intent), [
      AssistantIntent.consume,
      AssistantIntent.recommend,
      AssistantIntent.recipeShopping,
    ]);
  });

  test('to-taste seasoning with null quantity and unit is accepted', () {
    final i = RecipeIngredient.fromJson({
      'name': '소금',
      'quantity': null,
      'unit': null,
      'optional': false,
    });
    expect(i.unit, '');
    expect(i.quantity, isNull);
    final text = RecipeIngredient.fromJson({
      'name': '후추',
      'quantity': '약간',
      'unit': '',
    });
    expect(text.quantity, isNull);
    expect(
      RecipeIngredient.fromJson({
        'name': '두부',
        'quantity': '150',
        'unit': 'g',
      }).quantity,
      150,
    );
    // 쓸 수 없는 수량은 레시피를 버리지 않고 수량 미상으로 받음
    for (final bad in <Map<String, dynamic>>[
      {'quantity': 100, 'unit': null},
      {'quantity': 0, 'unit': 'g'},
      {'quantity': '1/2', 'unit': '개'},
      {'quantity': '150g', 'unit': 'g'},
    ]) {
      expect(RecipeIngredient.fromJson({'name': '두부', ...bad}).quantity, isNull);
    }
    expect(
      () => RecipeIngredient.fromJson({'name': '', 'quantity': 1, 'unit': '개'}),
      throwsFormatException,
    );
  });

  test('water from AI recipes is optional so it never hits shopping', () async {
    final good = AiService.demoRecipes.first.toJson();
    final service = AiService(
      baseUrl: 'https://example.invalid/ai',
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'recipes': [
                {
                  ...good,
                  'ingredients': [
                    for (final i in good['ingredients'] as List)
                      if ((i as Map)['name'] != '물') i,
                    {'name': '물', 'quantity': 200, 'unit': 'ml'},
                  ],
                },
              ],
            }),
          ),
          200,
        ),
      ),
    );
    addTearDown(service.dispose);
    final result = await service.recommend([]);
    expect(
      result.single.ingredients.singleWhere((i) => i.name == '물').optional,
      isTrue,
    );
  });

  test('snapshot keeps valid dates that carry a timezone offset', () {
    final store = _SnapshotStore([
      InventoryBatch(
        id: 'tofu',
        name: '두부',
        quantity: 1,
        unit: '개',
        expiryDate: DateTime(2026, 3, 1),
        expiryStatus: ExpiryStatus.actual,
      ),
    ]);
    addTearDown(store.dispose);
    final sharing = HouseholdService(store);
    final text = sharing.exportSnapshot().replaceAll(
      '2026-03-01T00:00:00.000',
      '2026-03-01T00:30:00+09:00',
    );
    expect(sharing.preview(text).batches.single.expiryDate, isNotNull);
  });

  testWidgets('undo snackbar closes by itself instead of covering input', (
    tester,
  ) async {
    final store = _HistoryStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => informUndo(context, store, '입고했어요'),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pump();
    expect(find.text('입고했어요'), findsOneWidget);
    expect(find.text('되돌리기'), findsOneWidget);
    // 등장 애니메이션이 끝난 뒤부터 표시 시간이 흐름
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('입고했어요'), findsNothing);
  });
}
