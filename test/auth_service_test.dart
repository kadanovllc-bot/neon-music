import 'package:flutter_test/flutter_test.dart';
import 'package:neon_music/auth_service.dart';

void main() {
  group('EfirAuthService.decodeChatEventData', () {
    test('decodes a single-line SSE JSON event', () {
      expect(
        EfirAuthService.decodeChatEventData(['{"type":"chat.message","id":"m1"}']),
        {'type': 'chat.message', 'id': 'm1'},
      );
    });

    test('joins multi-line SSE data fields with real newlines', () {
      expect(
        EfirAuthService.decodeChatEventData([
          '{',
          '"type":"chat.message",',
          '"id":"m2"',
          '}',
        ]),
        {'type': 'chat.message', 'id': 'm2'},
      );
    });

    test('ignores malformed and empty event payloads', () {
      expect(EfirAuthService.decodeChatEventData(['{broken']), isNull);
      expect(EfirAuthService.decodeChatEventData([]), isNull);
    });

    test('does not accept a non-object JSON payload', () {
      expect(EfirAuthService.decodeChatEventData(['[1,2,3]']), isNull);
    });
  });
}
