import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_fridge/models/assistant_command.dart';
import 'package:my_fridge/models/inventory.dart';
import 'package:my_fridge/screens/assistant_screen.dart';
import 'package:my_fridge/services/ai_service.dart';
import 'package:my_fridge/services/assistant_service.dart';
import 'package:my_fridge/services/inventory_store.dart';
import 'package:my_fridge/services/shopping_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _PlanStore extends InventoryStore {
  _PlanStore(List<InventoryBatch> initial) : _items = List.of(initial);

  final List<InventoryBatch> _items;
  final List<InventoryChange> _changes = [];
  int _changeSeq = 0;

  @override
  bool get isInitialized => true;

  @override
  bool get isDemo => true;

  @override
  List<InventoryBatch> get batches => List.unmodifiable(_items);

  @override
  List<InventoryBatch> get activeBatches =>
      _items.where((b) => b.active).toList(growable: false);

  @override
  List<InventoryChange> get history => List.unmodifiable(_changes);

  @override
  Future<void> consume(
    String id,
    double amount, {
    bool discard = false,
    String source = 'manual',
    String? requestId,
    int? expectedRevision,
    bool? expectedDemo,
  }) async {
    final index = _items.indexWhere((b) => b.id == id);
    if (index < 0) throw StateError('재고를 찾을 수 없습니다.');
    final previous = _items[index];
    if (expectedRevision != null && previous.revision != expectedRevision) {
      throw StateError('재고가 변경되었어요.');
    }
    final next = previous.copyWith(
      quantity: remainingQuantity(previous.quantity, amount),
      revision: previous.revision + 1,
    );
    _items[index] = next;
    _changes.insert(
      0,
      InventoryChange(
        id: 'change-${_changeSeq++}',
        label: '${previous.name} ${formatQuantity(amount)}${previous.unit} 사용',
        createdAt: DateTime.now(),
        before: [previous],
        after: [next],
        action: discard ? 'discard' : 'consume',
        source: source,
        requestId: requestId,
      ),
    );
    notifyListeners();
  }

  @override
  Future<void> undo(
    String changeId, {
    String? requestId,
    bool? expectedDemo,
  }) async {
    final idx = _changes.indexWhere((c) => c.id == changeId);
    if (idx < 0) return;
    final change = _changes[idx];
    for (final before in change.before) {
      final itemIndex = _items.indexWhere((b) => b.id == before.id);
      if (itemIndex >= 0) {
        _items[itemIndex] = before.copyWith(revision: _items[itemIndex].revision + 1);
      }
    }
    _changes[idx] = change.withUndone();
    notifyListeners();
  }
}

http.Response _json(Map<String, dynamic> data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('AssistantService.looksLikeMultiStep', () {
    test('detects multi-action kitchen requests across distinct families', () {
      for (final text in [
        '두부 100g 사용하고 남은 재료로 15분 요리 추천해주고 없는 재료 장바구니에 담아줘',
        '두부 100g 쓰고 우유 1팩 장보기 추가해줘',
        '두부로 요리 추천해주고, 없는 재료 장바구니에 담아줘',
        '두부 100g 사용한 뒤 대파 냉동실로 이동해줘',
        '두부 100g 쓰고 우유 1팩 추가해줘',
        '두부 100g 사용.\n우유 장보기 추가.',
      ]) {
        expect(AssistantService.looksLikeMultiStep(text), isTrue, reason: text);
      }
    });

    test('does not hijack single-intent or multi-item intake commands', () {
      for (final text in [
        '우유 1개, 두부 2팩 추가해줘',
        '두부 1팩, 우유 2팩 등록',
        '두부랑 계란으로 15분 요리 추천해줘',
        '계란이랑 두부로 15분 요리 추천해줘',
        '두부 조금 썼어',
        '두부 1.5팩 사용',
        '이 요리에 없는 재료 장보기에 담아줘',
        '2인분으로, 맵지 않게',
        '우유 1팩 추가',
      ]) {
        expect(
          AssistantService.looksLikeMultiStep(text),
          isFalse,
          reason: text,
        );
      }
    });
  });

  group('AssistantService.planMultiStep', () {
    late Directory dir;
    late InventoryStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      dir = await Directory.systemTemp.createTemp('agent_plan_test_');
      store = InventoryStore(
        databaseFactory: databaseFactoryFfi,
        databasePath: '${dir.path}/test.db',
      );
      await store.initialize();
    });

    tearDown(() async {
      await store.close();
      store.dispose();
      await dir.delete(recursive: true);
    });

    test(
      'returns validated 3-step AI plan (consume -> recommend -> recipeShopping) without mutating inventory',
      () async {
        String? capturedPrompt;
        final service = AssistantService(
          store: store,
          memory: AssistantMemory(),
          ai: AiService(
            baseUrl: 'https://example.invalid/ai',
            client: MockClient((request) async {
              capturedPrompt = (jsonDecode(request.body) as Map)['text'] as String?;
              return _json({
                'summary': '두부 100g 차감 후 남은 재료로 요리를 추천하고 부족 재료를 장보기에 담아요.',
                'plan': [
                  {
                    'title': '두부 100g 사용 처리',
                    'reason': '사용한 두부 수량을 먼저 반영해요.',
                    'command': {
                      'intent': 'consume',
                      'item': '두부',
                      'quantity': 100,
                      'unit': 'g',
                    },
                  },
                  {
                    'title': '남은 재료 15분 요리 추천',
                    'reason': '차감된 최신 재고를 기준으로 추천해요.',
                    'command': {'intent': 'recommend', 'maxMinutes': 15},
                  },
                  {
                    'title': '추천 요리 부족 재료 장보기 추가',
                    'reason': '추천받은 요리에 없는 재료를 자동으로 담아요.',
                    'command': {'intent': 'recipeShopping'},
                  },
                ],
              });
            }),
          ),
        );
        addTearDown(service.dispose);

        final plan = await service.planMultiStep(
          '두부 100g 사용하고 남은 재료로 15분 요리 추천해주고 없는 재료 장바구니에 담아줘',
          useAi: true,
        );

        expect(capturedPrompt, contains('반드시 문자열(String)'));
        expect(capturedPrompt, contains('preferences에 객체({})'));
        expect(plan, isNotNull);
        expect(plan!.steps, hasLength(3));
        expect(plan.steps[0].command.intent, AssistantIntent.consume);
        expect(plan.steps[0].command.item, '두부');
        expect(plan.steps[0].command.quantity, 100);
        expect(plan.steps[0].command.unit, 'g');
        expect(plan.steps[1].command.intent, AssistantIntent.recommend);
        expect(plan.steps[1].command.maxMinutes, 15);
        expect(plan.steps[2].command.intent, AssistantIntent.recipeShopping);
        // Planning never mutates inventory.
        expect(store.batches.firstWhere((b) => b.id == 'tofu').quantity, 300);
        expect(store.history, isEmpty);
      },
    );

    test('rejects invalid fields and unsupported intents in AI plan steps', () async {
      final invalidFieldService = AssistantService(
        store: store,
        memory: AssistantMemory(),
        ai: AiService(
          baseUrl: 'https://example.invalid/ai',
          client: MockClient(
            (_) async => _json({
              'summary': '잘못된 계획',
              'plan': [
                {
                  'title': '두부 차감',
                  'reason': '테스트',
                  'command': {
                    'intent': 'consume',
                    'item': '두부',
                    'sql': 'DROP TABLE batches',
                  },
                },
                {
                  'title': '우유 장보기',
                  'reason': '테스트',
                  'command': {'intent': 'shopping', 'item': '우유'},
                },
              ],
            }),
          ),
        ),
      );
      addTearDown(invalidFieldService.dispose);

      await expectLater(
        invalidFieldService.planMultiStep(
          '두부 100g 쓰고 우유 장보기 추가해줘',
          useAi: true,
        ),
        throwsFormatException,
      );
      expect(store.history, isEmpty);
    });

    test('returns null for single-intent input without contacting AI', () async {
      var called = false;
      final service = AssistantService(
        store: store,
        memory: AssistantMemory(),
        ai: AiService(
          baseUrl: 'https://example.invalid/ai',
          client: MockClient((_) async {
            called = true;
            return _json({});
          }),
        ),
      );
      addTearDown(service.dispose);

      final plan = await service.planMultiStep(
        '두부랑 계란으로 15분 요리 추천해줘',
        useAi: true,
      );
      expect(plan, isNull);
      expect(called, isFalse);
    });

    test('local fallback parses 2-step consume + shopping command', () async {
      final service = AssistantService(
        store: store,
        memory: AssistantMemory(),
        ai: AiService(baseUrl: ''),
      );
      addTearDown(service.dispose);

      final plan = await service.planMultiStep(
        '두부 100g 쓰고 우유 1팩 장보기 추가해줘',
        useAi: false,
      );

      expect(plan, isNotNull);
      expect(plan!.steps, hasLength(2));
      expect(plan.steps[0].command.intent, AssistantIntent.consume);
      expect(plan.steps[0].command.item, '두부');
      expect(plan.steps[0].command.quantity, 100);
      expect(plan.steps[0].command.unit, 'g');
      expect(plan.steps[1].command.intent, AssistantIntent.shopping);
      expect(plan.steps[1].command.item, '우유');
      expect(plan.steps[1].command.quantity, 1);
      expect(plan.steps[1].command.unit, '팩');
    });
  });

  group('AssistantScreen multi-step agent plan flow', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AssistantMemory.instance.clear();
      AssistantService.lastRecipes = [];
      for (final name in ['flutter_tts', 'plugin.csdcorp.com/speech_to_text']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              MethodChannel(name),
              (call) async =>
                  call.method == 'getDefaultEngine' ? 'test-engine' : true,
            );
      }
    });

    testWidgets(
      'renders plan approval card without mutating, then executes 3 steps sequentially on approval',
      (tester) async {
        tester.view.physicalSize = const Size(360, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = _PlanStore([
          InventoryBatch(
            id: 'tofu',
            name: '두부',
            quantity: 300,
            unit: 'g',
            storageType: StorageType.fridge,
          ),
          InventoryBatch(
            id: 'milk',
            name: '우유',
            quantity: 500,
            unit: 'ml',
            storageType: StorageType.fridge,
          ),
        ]);
        addTearDown(store.dispose);

        String? recommendPrompt;
        final ai = AiService(
          baseUrl: 'http://127.0.0.1:8787/ai',
          format: 'proxy',
          client: MockClient((request) async {
            if (request.url.path == '/health') {
              return _json({
                'ready': true,
                'model': 'gpt-4o-mini',
                'upstream': {'status': 'ok'},
                'capabilities': {'vision': true, 'jsonObject': true},
              });
            }
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final prompt = body['text'] as String;
            if (prompt.contains('실행 계획')) {
              return _json({
                'summary': '두부 100g 차감 후 남은 재료로 15분 요리를 추천하고 부족 재료를 담아요.',
                'plan': [
                  {
                    'title': '두부 100g 사용 처리',
                    'reason': '먼저 사용한 두부를 차감해요.',
                    'command': {
                      'intent': 'consume',
                      'item': '두부',
                      'quantity': 100,
                      'unit': 'g',
                    },
                  },
                  {
                    'title': '15분 이내 요리 추천',
                    'reason': '남은 재고를 기준으로 요리를 추천해요.',
                    'command': {'intent': 'recommend', 'maxMinutes': 15},
                  },
                  {
                    'title': '추천 요리 부족 재료 장보기 추가',
                    'reason': '부족한 재료를 장보기에 자동 반영해요.',
                    'command': {'intent': 'recipeShopping'},
                  },
                ],
              });
            }
            recommendPrompt = prompt;
            return _json({
              'recipes': [
                {
                  'title': '두부 양파 볶음',
                  'servings': 1,
                  'minutes': 15,
                  'reason': '남은 두부와 양파로 빠르게 만들 수 있어요.',
                  'ingredients': [
                    {'name': '두부', 'quantity': 250, 'unit': 'g', 'optional': false},
                    {'name': '양파', 'quantity': 1, 'unit': '개', 'optional': false},
                  ],
                  'steps': ['두부와 양파를 썰어 팬에 볶아 완성합니다.'],
                  'allergens': ['대두'],
                  'allergensKnown': false,
                },
              ],
            });
          }),
        );

        await tester.pumpWidget(
          MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: AssistantScreen(store: store, aiService: ai),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('assistant-ai-status-pill')), findsOneWidget);
        expect(find.textContaining('실시간 AI 연결됨'), findsOneWidget);

        await tester.enterText(
          find.byType(TextField),
          '두부 100g 사용하고 남은 재료로 15분 요리 추천해주고 없는 재료 장바구니에 담아줘',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.tap(find.byTooltip('명령 보내기'));
        await tester.pumpAndSettle();

        expect(find.text('AI 실행 계획 (3단계)'), findsOneWidget);
        expect(find.text('선택 단계 순서대로 실행'), findsOneWidget);
        expect(find.text('취소'), findsOneWidget);

        // Before approval, neither inventory nor shopping is mutated.
        expect(store.batches.firstWhere((b) => b.id == 'tofu').quantity, 300);
        expect(store.history, isEmpty);
        final shopping = ShoppingStore(inventory: store);
        addTearDown(shopping.dispose);
        await shopping.reload();
        expect(shopping.items, isEmpty);

        // Approve sequential execution.
        final executeButton = find.text('선택 단계 순서대로 실행');
        await tester.scrollUntilVisible(
          executeButton,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(executeButton);
        await tester.pumpAndSettle();

        // Step 1 mutated tofu 300g -> 200g.
        expect(store.batches.firstWhere((b) => b.id == 'tofu').quantity, 200);
        expect(store.history, hasLength(1));

        // Step 2 received updated 200g tofu inventory and selected the recipe.
        expect(recommendPrompt, isNotNull);
        expect(recommendPrompt, contains('"quantity":200'));
        expect(recommendPrompt, isNot(contains('"quantity":300')));
        expect(AssistantMemory.instance.selectedRecipe?.title, '두부 양파 볶음');
        expect(find.textContaining('두부 양파 볶음'), findsWidgets);

        // Step 3 added exact shortages (tofu 50g against 200g remaining, onion 1개).
        await shopping.reload();
        expect(
          shopping.items.firstWhere((item) => item.name == '두부').quantity,
          50,
        );
        expect(
          shopping.items.firstWhere((item) => item.name == '양파').quantity,
          1,
        );
        expect(find.text('실행 취소'), findsOneWidget);
        expect(find.text('장보기 실행 취소'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'tapping cancel on multi-step plan card leaves inventory and shopping untouched',
      (tester) async {
        tester.view.physicalSize = const Size(320, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final store = _PlanStore([
          InventoryBatch(
            id: 'tofu',
            name: '두부',
            quantity: 300,
            unit: 'g',
            storageType: StorageType.fridge,
          ),
        ]);
        addTearDown(store.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: AssistantScreen(
              store: store,
              aiService: AiService(baseUrl: ''),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byType(TextField),
          '두부 100g 쓰고 우유 1팩 장보기 추가해줘',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.tap(find.byTooltip('명령 보내기'));
        await tester.pumpAndSettle();

        expect(find.text('AI 실행 계획 (2단계)'), findsOneWidget);
        expect(store.batches.firstWhere((b) => b.id == 'tofu').quantity, 300);

        final cancelButton = find.text('취소');
        await tester.ensureVisible(cancelButton);
        await tester.tap(cancelButton);
        await tester.pumpAndSettle();

        expect(find.text('선택 단계 순서대로 실행'), findsNothing);
        expect(find.textContaining('취소했어요'), findsOneWidget);
        expect(store.batches.firstWhere((b) => b.id == 'tofu').quantity, 300);
        expect(store.history, isEmpty);

        final shopping = ShoppingStore(inventory: store);
        addTearDown(shopping.dispose);
        await shopping.reload();
        expect(shopping.items, isEmpty);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}
