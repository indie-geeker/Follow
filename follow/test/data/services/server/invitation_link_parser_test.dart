import 'package:flutter_test/flutter_test.dart';
import 'package:follow/data/services/server/invitation_link_parser.dart';

void main() {
  final token = List.filled(43, 'A').join();

  test('parses only the documented follow join link', () {
    final invitation = InvitationLinkParser().parse(
      'follow://join?server=https%3A%2F%2Fmusic.example.com&token=$token',
    );

    expect(invitation.serverOrigin, Uri.parse('https://music.example.com'));
    expect(invitation.token, token);
    expect(invitation.toString(), contains('token=[redacted]'));
    expect(invitation.toString(), isNot(contains(token)));
  });

  test('redacts secrets from parse failures', () {
    final secret = '${token}extra';

    expect(
      () => InvitationLinkParser().parse(
        'follow://join?server=https%3A%2F%2Fmusic.example.com&token=$secret',
      ),
      throwsA(
        isA<InvitationLinkException>().having(
          (error) => error.toString(),
          'message',
          isNot(contains(secret)),
        ),
      ),
    );
  });

  test('rejects unknown actions, duplicate fields, and extra fields', () {
    final parser = InvitationLinkParser();
    final values = [
      'follow://login?server=https%3A%2F%2Fmusic.example.com&token=$token',
      'follow://join?server=https%3A%2F%2Fmusic.example.com&server=https%3A%2F%2Fother.example.com&token=$token',
      'follow://join?server=https%3A%2F%2Fmusic.example.com&token=$token&token=$token',
      'follow://join?server=https%3A%2F%2Fmusic.example.com&token=$token&redirect=https%3A%2F%2Fevil.example',
    ];

    for (final value in values) {
      expect(
        () => parser.parse(value),
        throwsA(isA<InvitationLinkException>()),
      );
    }
  });

  test('rejects unsafe server origins and unexpected fragments', () {
    final parser = InvitationLinkParser();
    final origins = [
      'http://music.example.com',
      'https://user:password@music.example.com',
      'https://music.example.com/path',
      'https://music.example.com?redirect=https://evil.example',
    ];

    for (final origin in origins) {
      final link = Uri(
        scheme: 'follow',
        host: 'join',
        queryParameters: {'server': origin, 'token': token},
      ).toString();
      expect(() => parser.parse(link), throwsA(isA<InvitationLinkException>()));
    }
    expect(
      () => parser.parse(
        'follow://join?server=https%3A%2F%2Fmusic.example.com&token=$token#unexpected',
      ),
      throwsA(isA<InvitationLinkException>()),
    );
  });

  test('rejects oversized tokens and Unicode confusables', () {
    final parser = InvitationLinkParser();
    final oversized = List.filled(512, 'A').join();
    final values = [
      'follow://join?server=https%3A%2F%2Fmusic.example.com&token=$oversized',
      'follow://jοin?server=https%3A%2F%2Fmusic.example.com&token=$token',
      'follow://join?server=https%3A%2F%2Fmusic.exаmple.com&token=$token',
    ];

    for (final value in values) {
      expect(
        () => parser.parse(value),
        throwsA(isA<InvitationLinkException>()),
      );
    }
  });
}
