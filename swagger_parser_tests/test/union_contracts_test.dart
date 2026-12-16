@TestOn('vm')
@Timeout(Duration(minutes: 12))
library;

import 'dart:io';

import 'package:swagger_parser/swagger_parser.dart';
import 'package:test/test.dart';

import 'support/consumer_matrix.dart';
import 'support/test_platforms.dart';
import 'support/union_contracts_driver.dart';

void main() {
  test('builds shared unions and custom codecs with every serializer and HTTP client', () async {
    final Directory dir = await Directory('test')
        .createTemp('generated_union_contracts_');
    addTearDown(() => dir.delete(recursive: true));
    Future<void> write(String path, String text) async {
      final file = File('${dir.path}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    Future<void> dart(List<String> args) async {
      final ProcessResult result = await Process.run(
        Platform.resolvedExecutable,
        args,
      );
      stdout.writeln(
        '${args.join(' ')}: ${(result.stdout as String).trim().split('\n').last}',
      );
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    }

    await write(
      'analysis_options.yaml',
      'analyzer:\n  language:\n    strict-casts: true\n    strict-raw-types: true\n',
    );
    const loader = FileSchemaSourceLoader();
    final folders = <String>[];
    for (final version in ['v3_0', 'v3_2']) {
      for (final DtoSerializer serializer in DtoSerializer.values) {
        for (final HttpClientBackend backend in HttpClientBackend.values) {
          if (!isFocusedConsumer(serializer, backend)) {
            continue;
          }
          for (final enabled in [false, true]) {
            final folder =
                '${version}_${serializer.name}_${backend.name}_$enabled';
            folders.add(folder);
            Map<String, String>? expected;
            for (final ext in ['json', 'yaml']) {
              final fixture = 'composition/unions/$version.$ext';
              final GenerationResult
              result = await const SwaggerParserRunner().generate(
                await loader.loadPath(
                  '../swagger_parser/test/fixtures/$fixture',
                ),
                loader: loader,
                config: GenerationConfig(
                  serializer: serializer,
                  httpClient: backend,
                  decodeResponsesInBackground: enabled,
                  naming: NamingConfig(
                    replaceRules: enabled
                        ? const [
                            NameReplacementRule(
                              target: NamingTarget.models,
                              pattern: r'^ItemA$',
                              replacement: 'HTTPItemA',
                            ),
                          ]
                        : const [],
                  ),
                  typeMappings: const [
                    TypeMapping(
                      schema: '#/components/schemas/OffsetTime',
                      dartType: 'OffsetTimestamp',
                      importUrl:
                          'package:swagger_parser_tests/offset_timestamp.dart',
                      codec: TypeMappingCodec(
                        importUrl: 'package:swagger_parser_tests/offset_timestamp.dart',
                        fromJson: 'readOffsetTimestamp',
                        toJson: 'writeOffsetTimestamp',
                      ),
                    ),
                  ],
                ),
              );
              expect(result.diagnostics, isEmpty);
              final Map<String, String> files = {
                for (final file in result.files)
                  file.relativePath: file.content,
              };
              expected ??= files;
              expect(files, expected);
            }
            for (final MapEntry<String, String> file in expected!.entries) {
              await write('$folder/${file.key}', file.value);
            }
            await write(
              '${folder}_checks.dart',
              unionContractsDriver(folder, version, backend, enabled: enabled),
            );
          }
        }
      }
    }
    await write(
      'checks_test.dart',
      [
        "import 'package:test/test.dart';",
        for (final (i, folder) in folders.indexed)
          "import '${folder}_checks.dart' as check$i;",
        'void main() {',
        for (final (i, folder) in folders.indexed)
          "group('$folder', check$i.main);",
        '}',
      ].join('\n'),
    );
    await dart(['run', 'build_runner', 'build']);
    await dart(['run', 'build_runner', 'build']);
    await dart(['analyze', dir.path]);
    await dart(['test', '${dir.path}/checks_test.dart']);
    if (runChromeTests) {
      await dart(['test', '--platform=chrome', '${dir.path}/checks_test.dart']);
    }
  });
}
