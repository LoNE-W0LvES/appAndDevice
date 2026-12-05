import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../config/build_config.dart';
import '../providers/auth_provider.dart';
import '../widgets/ui.dart';
import 'qr_scan_screen.dart';
import 'signup_screen.dart';

/// Sign in (with 2FA when the account has it), or continue without an
/// account: scan a device QR code, or use offline mode. Which of these show
/// depends on the app build (signIn.account / qr / signUp).
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _keepLoggedIn = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (!_formKey.currentState!.validate()) return;
    final auth = context.read<AuthProvider>();
    final ok = await auth.signIn(
      email: _email.text.trim(),
      password: _password.text,
      keepLoggedIn: _keepLoggedIn,
    );
    if (!mounted) return;
    if (ok) {
      _goHome();
    } else if (auth.twoFactorPending) {
      await _twoFactorDialog();
      if (mounted && auth.isAuthenticated) _goHome();
    }
  }

  /// The root screen shows the device list once signed in or offline.
  /// Drop anything stacked on top of it.
  void _goHome() {
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Ask for the 2FA code: emailed code by default, or an authenticator app
  Future<void> _twoFactorDialog() async {
    final code = TextEditingController();
    bool authenticatorApp = false;
    final auth = context.read<AuthProvider>();

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Two-step sign in'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(authenticatorApp
                  ? 'Enter the 6-digit code from your authenticator app.'
                  : 'We emailed you a code. Enter it below.'),
              const SizedBox(height: 16),
              TextField(
                controller: code,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Code'),
              ),
              Consumer<AuthProvider>(
                builder: (context, a, _) => a.error == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(a.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                      ),
              ),
              const SizedBox(height: 8),
              Wrap(
                children: [
                  TextButton(
                    onPressed: () => setDialogState(() => authenticatorApp = !authenticatorApp),
                    child: Text(authenticatorApp ? 'Use email code instead' : 'Use authenticator app'),
                  ),
                  if (!authenticatorApp)
                    TextButton(
                      onPressed: () async {
                        await auth.resendTwoFactorCode();
                        if (ctx.mounted) toast(ctx, 'Code sent again');
                      },
                      child: const Text('Resend code'),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                auth.cancelTwoFactor();
                Navigator.pop(ctx);
              },
              child: const Text('Cancel'),
            ),
            Consumer<AuthProvider>(
              builder: (context, a, _) => FilledButton(
                onPressed: a.isLoading
                    ? null
                    : () async {
                        final ok = await a.verifyTwoFactor(code.text, authenticatorApp: authenticatorApp);
                        if (ok && ctx.mounted) Navigator.pop(ctx);
                      },
                child: const Text('Verify'),
              ),
            ),
          ],
        ),
      ),
    );
    code.dispose();
  }

  Future<void> _useOffline() async {
    await context.read<AuthProvider>().enterOfflineMode();
    if (mounted) _goHome();
  }

  void _scan() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const QrScanScreen()));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final config = BuildConfig.current;
    final version = Text(
      'Version ${AppConfig.appVersion}',
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall,
    );

    // QR only: no account sign-in in this app
    if (!config.accountSignIn) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const AppMark(),
                    const SizedBox(height: 24),
                    Text(
                      AppConfig.appName,
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text('Scan the QR code on your device to open it.', style: TextStyle(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 28),
                    FilledButton.icon(
                      onPressed: _scan,
                      icon: const Icon(Icons.qr_code_scanner, size: 18),
                      label: const Text('Scan QR'),
                    ),
                    const SizedBox(height: 24),
                    version,
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const AppMark(),
                    const SizedBox(height: 24),
                    Text(
                      'Sign in',
                      style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text('Use your ${AppConfig.appName} account.', style: TextStyle(color: scheme.onSurfaceVariant)),
                    const SizedBox(height: 28),
                    TextFormField(
                      controller: _email,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'Email'),
                      validator: (v) {
                        if (v == null || v.isEmpty) return 'Enter your email';
                        if (!v.contains('@')) return 'Enter a valid email';
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    PasswordField(
                      controller: _password,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _signIn(),
                      validator: (v) => (v == null || v.isEmpty) ? 'Enter your password' : null,
                    ),
                    const SizedBox(height: 4),
                    CheckboxListTile(
                      value: _keepLoggedIn,
                      onChanged: (v) => setState(() => _keepLoggedIn = v ?? false),
                      title: const Text('Keep me signed in'),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                    Consumer<AuthProvider>(
                      builder: (context, auth, _) => auth.error == null
                          ? const SizedBox(height: 8)
                          : Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Notice(auth.error!, tone: NoticeTone.error),
                            ),
                    ),
                    Consumer<AuthProvider>(
                      builder: (context, auth, _) => FilledButton(
                        onPressed: auth.isLoading ? null : _signIn,
                        child: auth.isLoading ? const Spinner() : const Text('Sign in'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (config.signUp)
                      TextButton(
                        onPressed: () =>
                            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SignupScreen())),
                        child: const Text('Create an account'),
                      ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        const Expanded(child: Divider()),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text('or', style: TextStyle(color: scheme.onSurfaceVariant)),
                        ),
                        const Expanded(child: Divider()),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        if (config.qrSignIn) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _scan,
                              icon: const Icon(Icons.qr_code_scanner, size: 18),
                              label: const Text('Scan QR'),
                            ),
                          ),
                          const SizedBox(width: 12),
                        ],
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _useOffline,
                            icon: const Icon(Icons.wifi_off, size: 18),
                            label: const Text('Use offline'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    version,
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// App logo: the build's logo image, else a water drop in a rounded square
class AppMark extends StatelessWidget {
  const AppMark({super.key});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final logo = BuildConfig.current.logo;
    final mark = Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(Icons.water_drop_outlined, color: primary, size: 26),
    );
    return Align(
      alignment: Alignment.centerLeft,
      child: logo == null
          ? mark
          : ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset(logo, width: 56, height: 56, fit: BoxFit.contain, errorBuilder: (_, __, ___) => mark),
            ),
    );
  }
}
