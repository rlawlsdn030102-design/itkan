import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:my_fridge/models/inventory.dart';
import 'package:my_fridge/screens/home_screen.dart';
import 'package:my_fridge/services/ai_service.dart';
import 'package:my_fridge/services/inventory_store.dart';

class _MemoryStore extends InventoryStore {
  final rows = demoInventory(DateTime.now());
  @override
  bool get isInitialized => true;
  @override
  List<InventoryBatch> get batches => rows;
  @override
  List<InventoryBatch> get activeBatches => rows;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({'kitchen_visited': true});
  });

  test('AiService.checkConnectionStatus parses proxy /health metadata', () async {
    final ai = AiService(
      baseUrl: 'http://127.0.0.1:8787/ai',
      format: 'proxy',
      client: MockClient((request) async {
        expect(request.url.toString(), 'http://127.0.0.1:8787/health');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ready': true,
              'model': 'gpt-4o-mini',
              'upstream': {'status': 'ok'},
              'capabilities': {'vision': true, 'jsonObject': true},
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(ai.dispose);

    final status = await ai.checkConnectionStatus();
    expect(status.configured, isTrue);
    expect(status.reachable, isTrue);
    expect(status.model, 'gpt-4o-mini');
    expect(status.supportsVision, isTrue);
    expect(status.badgeLabel, contains('실시간 AI 연결됨'));
    expect(status.badgeLabel, contains('gpt-4o-mini'));
  });

  test('AiService.requestStructuredWithImage validates size and MIME and sends imageDataUrl', () async {
    Map<String, dynamic>? sent;
    final ai = AiService(
      baseUrl: 'https://example.invalid/ai',
      format: 'proxy',
      client: MockClient((request) async {
        sent = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(jsonEncode({'answer': '{"candidates":[]}'})),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(ai.dispose);

    await expectLater(
      ai.requestStructuredWithImage('scan', imageBytes: Uint8List(0)),
      throwsFormatException,
    );
    await expectLater(
      ai.requestStructuredWithImage(
        'scan',
        imageBytes: Uint8List.fromList([1, 2, 3]),
        mimeType: 'image/gif',
      ),
      throwsFormatException,
    );

    final payload = await ai.requestStructuredWithImage(
      'scan fridge',
      imageBytes: Uint8List.fromList([1, 2, 3, 4]),
      mimeType: 'image/png',
    );
    expect(payload['candidates'], isEmpty);
    expect(sent?['text'], 'scan fridge');
    expect(sent?['jsonObject'], isTrue);
    expect(sent?['imageDataUrl'], startsWith('data:image/png;base64,'));
  });

  test('AiService.rescueExpiring filters tips to supplied expiring batches only', () async {
    final ai = AiService(
      baseUrl: 'https://example.invalid/ai',
      format: 'proxy',
      client: MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'answer': jsonEncode({
                'summary': '두부와 대파를 오늘 먼저 소진하세요.',
                'suggestedPreference': '두부와 대파를 함께 쓰는 15분 찌개',
                'storageTips': [
                  {'item': '두부', 'tip': '남은 두부는 깨끗한 물에 담가 밀폐 보관하세요.'},
                  {'item': '없는재료', 'tip': '무시되어야 하는 팁'},
                ],
              }),
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(ai.dispose);

    final now = DateTime.now();
    final brief = await ai.rescueExpiring([
      InventoryBatch(
        id: 'b1',
        name: '두부',
        quantity: 200,
        unit: 'g',
        storageType: StorageType.fridge,
        expiryDate: now.add(const Duration(days: 1)),
        expiryStatus: ExpiryStatus.actual,
      ),
    ]);
    expect(brief.summary, contains('두부'));
    expect(brief.storageTips.length, 1);
    expect(brief.storageTips.single.item, '두부');
  });

  testWidgets('HomeScreen AI tab renders status badge and one-tap expiring rescue card', (
    tester,
  ) async {
    final store = _MemoryStore();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      store.dispose();
    });

    int calls = 0;
    final ai = AiService(
      baseUrl: 'https://example.invalid/ai',
      format: 'proxy',
      client: MockClient((request) async {
        calls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final prompt = body['text'] as String;
        if (prompt.contains('구출 브리핑')) {
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'answer': jsonEncode({
                  'summary': '임박한 두부를 오늘 한 끼로 소진해 보세요.',
                  'suggestedPreference': '두부를 우선 소진하는 15분 요리',
                  'storageTips': [
                    {'item': '두부', 'tip': '남은 두부는 물에 담가 냉장 보관하세요.'},
                  ],
                }),
              }),
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'answer': jsonEncode({
                'recipes': [
                  {
                    'title': '두부 달걀 덮밥',
                    'servings': 1,
                    'minutes': 15,
                    'reason': '임박한 두부와 우유를 활용할 수 있어요.',
                    'ingredients': [
                      {'name': '두부', 'quantity': 150, 'unit': 'g', 'optional': false},
                      {'name': '우유', 'quantity': 100, 'unit': 'ml', 'optional': false},
                    ],
                    'steps': ['두부를 데워 덮밥으로 완성합니다.'],
                    'allergens': ['대두', '우유'],
                    'allergensKnown': false,
                  },
                ],
              }),
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );

    await tester.pumpWidget(MaterialApp(home: HomeScreen(store: store, aiService: ai)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('AI 요리'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const Key('expiring-rescue-button')),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('expiring-rescue-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ai-status-badge')), findsOneWidget);
    expect(find.byKey(const Key('expiring-rescue-card')), findsOneWidget);

    await tester.tap(find.byKey(const Key('expiring-rescue-button')));
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.text('임박한 두부를 오늘 한 끼로 소진해 보세요.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('두부 달걀 덮밥'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('두부 달걀 덮밥'), findsOneWidget);
  });
}
