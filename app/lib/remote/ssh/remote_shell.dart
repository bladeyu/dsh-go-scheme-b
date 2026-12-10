import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Result of one non-interactive remote command.
class RemoteExecResult {
  const RemoteExecResult(this.exitCode, this.stdout, this.stderr);

  final int? exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;
}

/// Something that can run a POSIX `sh` script on the remote: the SSH
/// session in production, a local `sh` in tests.
abstract class RemoteShell {
  /// Runs [script] with `sh -lc` (login shell, so `~/.profile` PATH tweaks
  /// apply whatever the account's own shell is).
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)});
}

/// SSH can finish a startup script before a background child releases the
/// session. Ordinary commands keep the full drain-and-exit contract of run.
abstract interface class RemoteBootstrapShell implements RemoteShell {
  Future<RemoteExecResult> runBootstrap(String script, {required Duration timeout});
}

/// A URL query value ends at a query separator, fragment or whitespace.
String redactRemoteTokens(String text) => text.replaceAll(RegExp(r'token=[^\s&#]+', caseSensitive: false), 'token=•••');

/// Single-quotes [value] for POSIX sh.
String shQuote(String value) => "'${value.replaceAll("'", r"'\''")}'";

/// Builds a command that runs [script] with `sh -l` **without ever putting the
/// script text in the command line**.
///
/// The old form `sh -lc '<script>'` broke on Windows OpenSSH: sshd wraps the
/// exec command through the account shell's own command-line parser (cmd.exe
/// or MSYS2/cygwin argv rules), which mangles quotes and backslashes before
/// `sh` ever sees them. A `printf '…\n'` lost its `\n`, and the `\` line
/// continuation in the dsh-path search turned into `syntax error near
/// unexpected token 'do'` / `unexpected EOF`. Quoting schemes cannot fix this
/// because the damage happens before `sh` is invoked.
///
/// Base64 sidesteps argv entirely: the command contains only a fixed,
/// quote-free scaffold and `[A-Za-z0-9+/=]` characters, which every shell
/// passes through unchanged. `base64 -d` writes the original bytes to the
/// stdin of `sh -l -s`, so the script is parsed by `sh` itself, not by the
/// account shell. `-l` keeps login-profile PATH tweaks; `-s` reads stdin.
String loginShell(String script) {
  final encoded = base64.encode(utf8.encode(script));
  return "printf %s '$encoded' | base64 -d | sh -l -s";
}

/// Runs scripts with the local `/bin/sh` (tests, and a "remote" that is this
/// machine).
class LocalProcessShell implements RemoteShell {
  LocalProcessShell({this.environment, this.workingDirectory});

  final Map<String, String>? environment;
  final String? workingDirectory;

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) async {
    final process = await Process.start(
      '/bin/sh',
      ['-c', script],
      environment: environment,
      workingDirectory: workingDirectory,
    );
    final out = process.stdout.transform(utf8.decoder).join();
    final err = process.stderr.transform(utf8.decoder).join();
    final code = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    return RemoteExecResult(code, await out, await err);
  }
}
