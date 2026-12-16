import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:vibic_flutter_preview/vibic_api.dart';

void main() {
  test('normal iOS release rejects an opt-in debug HTTP server', () {
    Uri? endpoint({
      bool iosDebug = true,
      bool internal = true,
      bool testFlight = false,
      bool demo = false,
      String? url,
    }) => configuredApiEndpoint(
      android: false,
      iosDebug: iosDebug,
      iosInternalTestFlight: testFlight,
      internalHttp: internal,
      hasDemoFlag: demo,
      apiUrl: url,
    );
    expect(endpoint().toString(), 'http://176.123.162.135:8080/v2');
    expect(endpoint(iosDebug: false), isNull);
    expect(
      endpoint(iosDebug: false, testFlight: true).toString(),
      internalV2Url,
    );
    expect(
      endpoint(iosDebug: false, testFlight: true, internal: false),
      isNull,
    );
    expect(endpoint(iosDebug: false, testFlight: true, demo: true), isNull);
    expect(
      endpoint(
        iosDebug: false,
        testFlight: true,
        url: 'https://example.org/v2',
      ),
      isNull,
    );
    expect(endpoint(internal: false), isNull);
    expect(endpoint(url: ''), isNull);
    expect(endpoint(url: 'https://example.org/v2'), isNull);
    expect(endpoint(demo: true), isNull);
    expect(endpoint(internal: false, url: internalV2Url), isNull);
    expect(
      endpoint(
        iosDebug: false,
        internal: false,
        url: 'https://example.org/v2',
      )?.scheme,
      'https',
    );
  });
  test('release URL has a single secure origin and a canonical API path', () {
    expect(
      secureApiEndpoint('https://api.example.org:8443/v2/').toString(),
      'https://api.example.org:8443/v2',
    );
    expect(secureApiEndpoint('https://test.example.org/v2')?.path, '/v2');
    for (final input in [
      '',
      'http://example.org/v2',
      'ws://example.org/v2',
      'https://example.org',
      'https://example.org/v1',
      'https://example.org/../v2',
      'https://example.org//v2',
      'https://example.org/v2?token=example',
      'https://example.org/v2#fragment',
      'https://user:pass@example.org/v2',
      'https://bad..host/v2',
      'https://-test/v2',
      'https://host:0/v2',
      'https://host:65536/v2',
      'https://host/v2\n',
    ]) {
      expect(secureApiEndpoint(input), isNull, reason: input);
    }
  });

  test('no configuration never contacts a fallback host or restores old credentials', () async {
    if (const bool.hasEnvironment('VIBIC_API_URL') ||
        const bool.hasEnvironment('VIBIC_INTERNAL_HTTP'))
      return;
    final api = VibicApi(
      client: MockClient((_) async => fail('unexpected network')),
    );
    expect(api.secureTransport, isFalse);
    expect(api.hasRealtime, isFalse);
    expect(await api.restoreSession(), isNull);
    await expectLater(
      api.sendCode('+70000000000'),
      throwsA(isA<VibicProblem>()),
    );
  });

  test('Android main and Apple app have no HTTP exceptions', () {
    final android = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(android, contains('cleartextTrafficPermitted="false"'));
    expect(android, isNot(contains('cleartextTrafficPermitted="true"')));
    final internal = File(
      'android/app/src/internalHttp/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(RegExp('<domain ').allMatches(internal), hasLength(1));
    expect(
      internal,
      contains('includeSubdomains="false">176.123.162.135</domain>'),
    );
    final apple = File('ios/Runner/Info.plist').readAsStringSync();
    expect(apple, isNot(contains('NSExceptionAllowsInsecureHTTPLoads')));
    expect(apple, isNot(contains('NSAllowsArbitraryLoads')));
  });
}
