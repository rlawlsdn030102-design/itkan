import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_fridge/models/assistant_command.dart';
import 'package:my_fridge/models/inventory.dart';
import 'package:my_fridge/models/recipe.dart';
import 'package:my_fridge/screens/intake_screen.dart';
import 'package:my_fridge/services/ai_service.dart';
import 'package:my_fridge/services/assistant_service.dart';
import 'package:my_fridge/services/intake_ai_service.dart';

void main() {
  group('Expiring rescue priorityBatchIds recommendation', () {
    test(
      'keeps full active inventory visible and allows realistic dishes using any compatible expiring item',
      () async {
        String? capturedPrompt;
        final service = AiService(
          baseUrl: 'https://example.invalid/ai',
          client: MockClient((request) async {
            capturedPrompt = jsonDecode(request.body)['text'] as String;
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'recipes': [
                    {
                      'title': '두부 김치찌개',
                      'servings': 1,
                      'minutes': 20,
                      'reason': '임박한 두부와 보유한 김치·대파로 만드는 가정식이에요.',
                      'ingredients': [
                        {'name': '두부', 'quantity': 150, 'unit': 'g', 'optional': false},
                        {'name': '김치', 'quantity': 200, 'unit': 'g', 'optional': false},
                        {'name': '대파', 'quantity': 30, 'unit': 'g', 'optional': false},
                      ],
                      'steps': ['김치와 두부를 끓이고 대파를 넣어 완성합니다.'],
                      'allergens': ['대두'],
                      'allergensKnown': false,
                    },
                  ],
                }),
              ),
              200,
            );
          }),
        );
        addTearDown(service.dispose);

        final inventory = [
          InventoryBatch(id: 'tofu', name: '두부', quantity: 300, unit: 'g'),
          InventoryBatch(id: 'milk', name: '우유', quantity: 500, unit: 'ml'),
          InventoryBatch(id: 'kimchi', name: '김치', quantity: 500, unit: 'g'),
          InventoryBatch(id: 'leek', name: '대파', quantity: 100, unit: 'g'),
        ];

        final result = await service.recommend(
          inventory,
          priorityBatchIds: {'tofu', 'milk'},
        );

        expect(capturedPrompt, contains('김치'));
        expect(capturedPrompt, contains('대파'));
        expect(capturedPrompt, contains('어울리지 않는 임박 재료'));
        expect(result, hasLength(1));
        expect(result.single.title, '두부 김치찌개');
        expect(result.single.preferredBatchIds, ['tofu']);
      },
    );

    test('rejects recipes that use none of the priority expiring items', () async {
      final service = AiService(
        baseUrl: 'https://example.invalid/ai',
        client: MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'recipes': [
                  {
                    'title': '김치 볶음밥',
                    'servings': 1,
                    'minutes': 15,
                    'reason': '김치로 볶아요.',
                    'ingredients': [
                      {'name': '김치', 'quantity': 150, 'unit': 'g', 'optional': false},
                    ],
                    'steps': ['김치를 볶습니다.'],
                    'allergens': <String>[],
                    'allergensKnown': false,
                  },
                ],
              }),
            ),
            200,
          ),
        ),
      );
      addTearDown(service.dispose);

      await expectLater(
        service.recommend(
          [
            InventoryBatch(id: 'tofu', name: '두부', quantity: 300, unit: 'g'),
            InventoryBatch(id: 'kimchi', name: '김치', quantity: 500, unit: 'g'),
          ],
          priorityBatchIds: {'tofu'},
        ),
        throwsFormatException,
      );
    });
  });

  group('Receipt OCR candidate filtering and AI whitespace tolerance', () {
    test('receiptCandidates filters store headers, payment, bags, dates, and table headers', () {
      const ocrText = '''
이마트 역삼점
대표자 홍길동
거래일시 2026-12-04 18:22:10
POS 03 담당 김OO
품명 단가 수량 금액
001 *서울우유 1L 2,980 1 2,980
002 [면세] 국산콩 두부 1,800 2 3,600
003 대파 1단 2,500원
004 종량제봉투 20L 750
면세물품 6,100
8801234567890
소계 9,830
할인금액 -500
신한카드 일시불 승인
신세계포인트 적립 93
교환 및 환불은 7일 이내 가능합니다.
감사합니다.
''';
      final names = receiptCandidates(ocrText).map((b) => b.name).toList();
      expect(names, ['서울우유 1L', '국산콩 두부', '대파 1단']);
    });

    test('IntakeAiService.decode tolerates OCR whitespace differences in evidence', () {
      final result = IntakeAiService.decode(
        {
          'candidates': [
            {
              'name': '두부',
              'quantity': 1,
              'unit': '팩',
              'category': '가공식품',
              'evidence': '국산콩 두부 1팩',
            },
          ],
        },
        '국산콩   두부\n1팩  3,200원',
      );
      expect(result, hasLength(1));
      expect(result.single.batch.name, '두부');
      expect(result.single.needsQuantityReview, isFalse);
    });

    test('localIntakeCandidates handles Korean numbers and natural verbs', () {
      final items = localIntakeCandidates(
        '우유 두 팩, 달걀 6개 샀어',
        StorageType.fridge,
      );
      expect(
        items.map((b) => [b.name, b.quantity, b.unit]),
        [
          ['우유', 2.0, '팩'],
          ['달걀', 6.0, '개'],
        ],
      );
    });
  });

  group('Assistant units, numeric tolerance, and natural Korean parsing', () {
    test('accepts 봉/병/캔 units and integer-valued doubles', () {
      final cmd = AssistantCommand.fromJson({
        'intent': 'create',
        'item': '참기름',
        'quantity': 1,
        'unit': '병',
        'maxMinutes': 15.0,
        'servings': 2.0,
      });
      expect(cmd.unit, '병');
      expect(cmd.maxMinutes, 15);
      expect(cmd.servings, 2);

      final recipe = Recipe.fromJson({
        'title': '달걀국',
        'servings': 1.0,
        'minutes': 10.0,
        'ingredients': [
          {'name': '달걀', 'quantity': 2, 'unit': '개'},
        ],
        'steps': ['끓입니다.'],
      });
      expect(recipe.servings, 1);
      expect(recipe.minutes, 10);
    });

    test('parseLocal handles 썼어 with explicit quantity and detects ~는데 multi-step', () {
      final consumed = AssistantService.parseLocal('두부 100g 썼어');
      expect(consumed.intent, AssistantIntent.consume);
      expect(consumed.item, '두부');
      expect(consumed.quantity, 100);
      expect(consumed.unit, 'g');

      final bottle = AssistantService.parseLocal('참기름 1병 추가');
      expect(bottle.intent, AssistantIntent.create);
      expect(bottle.item, '참기름');
      expect(bottle.unit, '병');

      expect(
        AssistantService.looksLikeMultiStep(
          '두부 100g 썼는데 남은 재료로 15분 요리 추천해줘',
        ),
        isTrue,
      );
    });
  });
}
