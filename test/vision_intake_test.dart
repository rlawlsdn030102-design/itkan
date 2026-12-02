import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:my_fridge/models/inventory.dart';
import 'package:my_fridge/screens/intake_screen.dart';
import 'package:my_fridge/services/ai_service.dart';
import 'package:my_fridge/services/intake_ai_service.dart';
import 'package:my_fridge/services/inventory_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestInventoryStore extends InventoryStore {
  final rows = <InventoryBatch>[];
  final changes = <InventoryChange>[];

  @override
  bool get isDemo => false;

  @override
  List<InventoryBatch> get batches => List.unmodifiable(rows);

  @override
  List<InventoryBatch> get activeBatches =>
      rows.where((b) => b.active).toList();

  @override
  List<InventoryChange> get history => List.unmodifiable(changes);

  @override
  Future<Set<String>> referencedPhotoFiles() async => {};

  @override
  Future<void> close() async {}

  @override
  Future<void> addMany(
    List<InventoryBatch> batches, {
    String source = 'manual',
    String? requestId,
    bool? expectedDemo,
  }) async {
    rows.addAll(batches);
    changes.insert(
      0,
      InventoryChange(
        id: 'vision-change-${changes.length}',
        label: '입고',
        createdAt: DateTime(2026, 12, 2),
        before: const [],
        after: List.of(batches),
        action: 'add',
        source: source,
        requestId: requestId,
      ),
    );
    notifyListeners();
  }
}

http.Response _jsonResponse(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IntakeAiService.decodeVision', () {
    test(
      'maps storage, category, valid quantity/unit, estimated expiryDate, and Vision evidence',
      () {
        final candidates = IntakeAiService.decodeVision({
          'candidates': [
            {
              'name': '두부',
              'quantity': 1,
              'unit': '팩',
              'category': '가공식품',
              'storage': 'fridge',
              'expiryDate': '2026-12-10',
              'note': '사진 중앙 흰색 두부 팩',
            },
            {
              'name': '냉동 만두',
              'quantity': 2,
              'unit': '봉',
              'category': '냉동식품',
              'storage': 'freezer',
              'expiryDate': null,
              'note': '상단 선반 지퍼백 포장',
            },
            {
              'name': '참기름',
              'quantity': 300,
              'unit': 'ml',
              'category': '알수없는분류',
              'storage': 'pantry',
              'expiryDate': '2026-02-30',
              'note': '갈색 유리병',
            },
          ],
        });

        expect(candidates, hasLength(3));

        final tofu = candidates[0];
        expect(tofu.batch.name, '두부');
        expect(tofu.batch.quantity, 1);
        expect(tofu.batch.unit, '팩');
        expect(tofu.batch.category, '가공식품');
        expect(tofu.batch.storageType, StorageType.fridge);
        expect(tofu.batch.expiryDate, DateTime(2026, 12, 10));
        expect(tofu.batch.expiryStatus, ExpiryStatus.estimated);
        expect(tofu.needsQuantityReview, isFalse);
        expect(tofu.evidence, contains('AI Vision'));
        expect(tofu.evidence, contains('사진 중앙 흰색 두부 팩'));

        final dumpling = candidates[1];
        expect(dumpling.batch.storageType, StorageType.freezer);
        expect(dumpling.batch.category, '냉동식품');
        expect(dumpling.batch.expiryDate, isNull);
        expect(dumpling.batch.expiryStatus, ExpiryStatus.unknown);
        expect(dumpling.needsQuantityReview, isFalse);

        final oil = candidates[2];
        expect(oil.batch.storageType, StorageType.pantry);
        expect(oil.batch.category, '기타');
        expect(oil.batch.expiryDate, isNull);
        expect(oil.batch.expiryStatus, ExpiryStatus.unknown);
        expect(oil.batch.quantity, 300);
        expect(oil.batch.unit, 'ml');
        expect(oil.needsQuantityReview, isFalse);

        expect(
          candidates.map((c) => c.batch.id).toSet(),
          hasLength(candidates.length),
        );
      },
    );

    test(
      'missing or invalid quantity/unit falls back to 1개 with needsQuantityReview=true and defaultStorage',
      () {
        final candidates = IntakeAiService.decodeVision(
          {
            'candidates': [
              {
                'name': '대파',
                'quantity': null,
                'unit': null,
                'category': '채소',
                'note': '왼쪽 야채칸 대파 묶음',
              },
              {
                'name': '사과',
                'quantity': -2,
                'unit': '박스',
                'category': '과일',
                'storage': 'unknown_place',
              },
            ],
          },
          defaultStorage: StorageType.pantry,
        );

        expect(candidates, hasLength(2));
        for (final candidate in candidates) {
          expect(candidate.batch.quantity, 1);
          expect(candidate.batch.unit, '개');
          expect(candidate.batch.storageType, StorageType.pantry);
          expect(candidate.needsQuantityReview, isTrue);
          expect(candidate.evidence, contains('AI Vision'));
        }
      },
    );

    test('accepts empty candidates list', () {
      expect(IntakeAiService.decodeVision({'candidates': []}), isEmpty);
    });

    test('rejects malformed payloads with FormatException', () {
      expect(
        () => IntakeAiService.decodeVision({'candidates': 'not-a-list'}),
        throwsFormatException,
      );
      expect(
        () => IntakeAiService.decodeVision({
          'candidates': List.generate(
            21,
            (i) => {'name': '품목$i', 'quantity': 1, 'unit': '개'},
          ),
        }),
        throwsFormatException,
      );
      expect(
        () => IntakeAiService.decodeVision({
          'candidates': ['not-a-map'],
        }),
        throwsFormatException,
      );
      expect(
        () => IntakeAiService.decodeVision({
          'candidates': [
            {'name': '   ', 'quantity': 1, 'unit': '개'},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => IntakeAiService.decodeVision({
          'candidates': [
            {'name': '가' * 41, 'quantity': 1, 'unit': '개'},
          ],
        }),
        throwsFormatException,
      );
    });
  });

  group('IntakeAiService.parseImage', () {
    test('sends multimodal request and decodes Vision response', () async {
      final ai = AiService(
        baseUrl: 'https://example.invalid/ai',
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['text'], contains('expiryDate'));
          expect(body['text'], contains('가공식품'));
          expect(
            body['imageDataUrl'],
            startsWith('data:image/webp;base64,'),
          );
          return _jsonResponse({
            'candidates': [
              {
                'name': '우유',
                'quantity': 1,
                'unit': 'L',
                'category': '유제품',
                'storage': 'fridge',
                'expiryDate': '2026-12-15',
                'note': '1L 우유 팩 상단 날짜 인쇄',
              },
            ],
          });
        }),
      );
      addTearDown(ai.dispose);

      final result = await IntakeAiService(ai).parseImage(
        Uint8List.fromList([0x52, 0x49, 0x46, 0x46]),
        mimeType: 'image/webp',
      );

      expect(result, hasLength(1));
      expect(result.single.batch.name, '우유');
      expect(result.single.batch.quantity, 1);
      expect(result.single.batch.unit, 'L');
      expect(result.single.batch.category, '유제품');
      expect(result.single.batch.expiryDate, DateTime(2026, 12, 15));
      expect(result.single.batch.expiryStatus, ExpiryStatus.estimated);
      expect(result.single.needsQuantityReview, isFalse);
    });

    test('rejects empty bytes, oversized bytes, and unsupported MIME', () async {
      final ai = AiService(
        baseUrl: 'https://example.invalid/ai',
        client: MockClient((_) async => _jsonResponse({'candidates': []})),
      );
      addTearDown(ai.dispose);
      final service = IntakeAiService(ai);

      await expectLater(
        service.parseImage(Uint8List(0)),
        throwsFormatException,
      );
      await expectLater(
        service.parseImage(Uint8List(AiService.maxVisionImageBytes + 1)),
        throwsFormatException,
      );
      await expectLater(
        service.parseImage(
          Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/gif',
        ),
        throwsFormatException,
      );
    });
  });

  group('IntakeScreen Vision AI widget flow', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({'kitchen_visited': true});
    });

    testWidgets(
      'scans photo via Vision AI, opens CandidateScreen, and saves selected items to InventoryStore',
      (tester) async {
        final store = _TestInventoryStore();
        addTearDown(store.dispose);

        ImageSource? requestedSource;
        final ai = AiService(
          baseUrl: 'https://example.invalid/ai',
          client: MockClient((request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(
              body['imageDataUrl'],
              startsWith('data:image/png;base64,'),
            );
            return _jsonResponse({
              'candidates': [
                {
                  'name': '두부',
                  'quantity': 2,
                  'unit': '팩',
                  'category': '가공식품',
                  'storage': 'fridge',
                  'expiryDate': '2026-12-20',
                  'note': '사진 중앙 흰색 두부 팩 2개',
                },
                {
                  'name': '대파',
                  'quantity': null,
                  'unit': null,
                  'category': '채소',
                  'storage': 'fridge',
                  'expiryDate': null,
                  'note': '사진 왼쪽 대파 묶음',
                },
              ],
            });
          }),
        );
        addTearDown(ai.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: IntakeScreen(
              store: store,
              aiService: ai,
              pickVisionImage: (source) async {
                requestedSource = source;
                return XFile.fromData(
                  Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]),
                  name: 'fridge.png',
                  mimeType: 'image/png',
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('식재료·냉장고 사진 AI 스캔 (갤러리)'), findsOneWidget);
        expect(find.text('식재료·냉장고 사진 AI 촬영'), findsOneWidget);

        await tester.tap(find.text('식재료·냉장고 사진 AI 스캔 (갤러리)'));
        await tester.pumpAndSettle();

        expect(requestedSource, ImageSource.gallery);
        expect(find.byType(CandidateScreen), findsOneWidget);
        expect(
          find.text(
            'AI Vision이 사진에서 인식한 초안입니다. 수량·보관위치·소비기한을 확인한 뒤 입고할 항목을 선택해주세요.',
          ),
          findsOneWidget,
        );
        expect(find.text('두부'), findsOneWidget);
        expect(find.text('대파'), findsOneWidget);
        expect(
          find.text('사진 근거: AI Vision 추정 · 사진 중앙 흰색 두부 팩 2개'),
          findsOneWidget,
        );

        final tofuTile = find.widgetWithText(CheckboxListTile, '두부');
        final greenOnionTile = find.widgetWithText(CheckboxListTile, '대파');
        expect(
          tester.widget<CheckboxListTile>(tofuTile).onChanged,
          isNotNull,
        );
        expect(
          tester.widget<CheckboxListTile>(greenOnionTile).onChanged,
          isNull,
        );

        await tester.tap(tofuTile);
        await tester.pumpAndSettle();

        expect(find.text('선택한 1개 항목 입고'), findsOneWidget);
        await tester.tap(find.text('선택한 1개 항목 입고'));
        await tester.pumpAndSettle();

        expect(store.batches, isEmpty);
        await tester.tap(find.text('확인하고 입고'));
        await tester.pumpAndSettle();

        expect(find.byType(CandidateScreen), findsNothing);
        expect(store.batches, hasLength(1));
        final saved = store.batches.single;
        expect(saved.name, '두부');
        expect(saved.quantity, 2);
        expect(saved.unit, '팩');
        expect(saved.category, '가공식품');
        expect(saved.storageType, StorageType.fridge);
        expect(saved.expiryDate, DateTime(2026, 12, 20));
        expect(saved.expiryStatus, ExpiryStatus.estimated);
        expect(store.history.single.source, 'vision');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'shows informative message without crashing when AI is not configured',
      (tester) async {
        final store = _TestInventoryStore();
        addTearDown(store.dispose);
        final unconfiguredAi = AiService(baseUrl: '');
        addTearDown(unconfiguredAi.dispose);

        var pickerCalled = false;
        await tester.pumpWidget(
          MaterialApp(
            home: IntakeScreen(
              store: store,
              aiService: unconfiguredAi,
              pickVisionImage: (_) async {
                pickerCalled = true;
                return null;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('식재료·냉장고 사진 AI 촬영'));
        await tester.pumpAndSettle();

        expect(pickerCalled, isFalse);
        expect(find.byType(CandidateScreen), findsNothing);
        expect(find.textContaining('실시간 AI 연결 설정이 필요해요'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  });
}
