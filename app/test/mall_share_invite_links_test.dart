import 'package:flutter_test/flutter_test.dart';
import 'package:pathguide/mall/mall_share_invite.dart';

const token = 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
void main() {
  test('one invitation code, same secure link for copy and QR; no secret in HTTP path', () {
    final codec = MallInviteLinkCodec('invite.invalid');
    final url = codec.link(token);
    expect(url.toString(), 'https://invite.invalid/m#$token');
    expect(codec.parse(url.toString()), token);
    expect(codec.parse(token), token);
    expect(url.path, '/m');
  });
  test('wrong scheme, host, port, path, query, extra fragment, credentials and bad codes rejected', () {
    final codec = MallInviteLinkCodec('invite.invalid');
    for (final bad in [
      '',
      'http://invite.invalid/m#$token',
      'https://evil.invalid/m#$token',
      'https://invite.invalid:444/m#$token',
      'https://invite.invalid/m/$token',
      'https://invite.invalid/m?a=1#$token',
      'https://other@invite.invalid/m#$token',
      'https://invite.invalid/m#${token}A',
      'https://invite.invalid/m#${token.substring(1)}B',
      'bad',
    ]) {
      expect(() => codec.parse(bad), throwsFormatException, reason: bad);
    }
    expect(() => MallInviteLinkCodec('').link(token), throwsStateError);
  });

  test('pending deep link never replaces navigation; only valid same host accepted', () {
    final inbox = MallInviteInbox(
      codec: const MallInviteLinkCodec('invite.invalid'),
    );
    addTearDown(inbox.dispose);
    expect(inbox.receive('https://evil.invalid/m#$token'), false);
    expect(inbox.receive(token), false);
    expect(inbox.receive('https://invite.invalid/m#$token'), true);
    expect(inbox.take(safeToInterrupt: false), isNull);
    expect(inbox.hasPending, true);
    final first = inbox.take(safeToInterrupt: true)!;
    expect(first.code, token);
    expect(inbox.hasPending, false);
    expect(inbox.receive('https://invite.invalid/m#$token'), true);
    expect(inbox.hasPending, false);
    expect(inbox.take(safeToInterrupt: true), isNull);
    inbox.complete(first);
    expect(inbox.receive('https://invite.invalid/m#$token'), true);
    expect(inbox.hasPending, true);
    final second = inbox.take(safeToInterrupt: true)!;
    expect(second.code, token);
    inbox.complete(first);
    expect(inbox.receive('https://invite.invalid/m#$token'), true);
    expect(inbox.hasPending, false);
    inbox.complete(second);
  });
}
