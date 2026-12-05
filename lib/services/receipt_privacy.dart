import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Only this digest is kept for duplicate detection. Layout whitespace is ignored.
String receiptFingerprint(String text) => sha256
    .convert(utf8.encode(text.replaceAll(RegExp(r'\s+'), '').toLowerCase()))
    .toString();

final _sensitiveLineKeyword = RegExp(
  r'주소|배송지|수령인|전화|연락처|주문번호|승인번호|카드번호|고객명',
);

final _koreanAddressPattern = RegExp(
  r'(?:[가-힣]+(?:시|도|구|군|읍|면)\s+[가-힣]+(?:구|군|읍|면|동|로|길)|[가-힣]{2,}(?:번길|대로)\s*\d+|(?:^|\s)(?!(?:냉동|우동|봄동|반동|대동|소동|수동|활동|생동|해동|감동|부동|어동|오동|만동|사동|고동|배동|행동|신동|구동|자동|연동|변동|진동|운동|공동|전동|[가-힣]*제로)(?=\s))[가-힣]{2,}(?:동|로|길)\s+\d+(?:-\d+)?(?![\d.,]|\s*(?:g|kg|ml|l|개|팩|봉|병|캔|입|인분|원)))',
  caseSensitive: false,
);

final _phoneOrEmailOrCard = RegExp(
  r'\b01[016789][-. ]?\d{3,4}[-. ]?\d{4}\b|\b\d{2,4}[-. ]\d{3,4}[-. ]\d{4}\b|\b\d{4}[-\s*]{1,2}[\d*]{4}[-\s*]{1,2}[\d*]{4}[-\s*]{1,2}\d{4}\b|[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}',
);

/// Standalone 12..19 digit card/account numbers (excluding EAN-13 `880...`
/// barcodes when accompanied by Korean product text on the same line).
final _longDigits = RegExp(r'\b\d{12,19}\b');

/// Redact sensitive receipt lines before displaying candidate text.
/// OCR stays on device; this function does not send text to a server.
String redactReceipt(String raw) => raw
    .split('\n')
    .map((line) {
      if (_sensitiveLineKeyword.hasMatch(line) ||
          _koreanAddressPattern.hasMatch(line) ||
          _phoneOrEmailOrCard.hasMatch(line)) {
        return '[개인정보 가림]';
      }
      if (_longDigits.hasMatch(line)) {
        final hasProductText = RegExp(r'[가-힣]{2,}').hasMatch(line);
        final isKoreanEan13 = RegExp(r'\b880\d{10}\b').hasMatch(line);
        if (hasProductText && isKoreanEan13) {
          // 바코드를 지운 뒤 같은 줄에 남은 다른 긴 번호(카드·계좌 등)도 가림
          return line
              .replaceAll(RegExp(r'\b880\d{10}\b'), '')
              .replaceAll(_longDigits, '')
              .trim();
        }
        return '[개인정보 가림]';
      }
      return line;
    })
    .join('\n');
