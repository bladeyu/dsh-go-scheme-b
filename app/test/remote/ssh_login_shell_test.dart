import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/remote/ssh/remote_shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The script must travel to the remote `sh` byte-for-byte. Windows OpenSSH
  // re-parses the exec command line through cmd.exe / MSYS2 argv rules, which
  // mangles quotes and backslashes before `sh` sees them, so the script is
  // carried as base64 through a pipe into `sh -l -s` and never placed in argv.
  test('loginShell preserves continuations and printf escapes', () async {
    final script = 'printf "FMT %s\\n" ok\n'
        'for c in x \\\n'
        '              y; do printf "ITEM %s\\n" "\\\$c"; done\n';
    final result = await Process.run('sh', ['-c', loginShell(script)]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, 'FMT ok\nITEM x\nITEM y\n');
    expect(result.stderr, isEmpty);
  }, skip: Platform.isWindows ? 'needs a POSIX sh on the host' : false);

  test('loginShell carries the script as base64, never in argv', () {
    const script = "printf 'DSHAPP home %s\\n' \"\$HOME\"\nfor c in a b \\\n  do echo \$c; done\n";
    final command = loginShell(script);
    expect(command, startsWith("printf %s '"));
    expect(command, endsWith("' | base64 -d | sh -l -s"));
    // No raw script fragment leaks into the command line.
    expect(command, isNot(contains('DSHAPP')));
    expect(command, isNot(contains('for c in')));
    // Base64 payload round-trips to the exact original script bytes.
    final payload = command.substring("printf %s '".length, command.length - "' | base64 -d | sh -l -s".length);
    expect(utf8.decode(base64.decode(payload)), script);
    // The scaffold has no characters that Windows argv parsing can eat.
    expect(RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(payload), isTrue);
  });
}
