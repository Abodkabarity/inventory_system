import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../core/app_theme.dart';
import '../../verification/workspace_visuals.dart';
import '../bloc/mobile_order_bloc.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  final passwordFocus = FocusNode();
  bool hidePassword = true;

  void submit() {
    final bloc = context.read<MobileOrderBloc>();
    if (bloc.state.status == MobileOrderStatus.authenticating) return;
    FocusManager.instance.primaryFocus?.unfocus();
    bloc.add(LoginSubmitted(email: email.text.trim(), password: password.text));
  }

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    passwordFocus.dispose();
    super.dispose();
  }

  InputDecoration field(String label, IconData icon, {Widget? suffix}) =>
      InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.never,
        labelStyle: const TextStyle(color: workspaceMuted, fontSize: 17),
        filled: true,
        fillColor: const Color(0xfff0f8ff),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 18,
          vertical: 19,
        ),
        prefixIcon: SizedBox(
          width: 62,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: workspaceNavy, size: 25),
              const SizedBox(width: 12),
              Container(width: 1, height: 24, color: const Color(0xffbdd7ed)),
            ],
          ),
        ),
        suffixIcon: suffix,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(21),
          borderSide: const BorderSide(color: Color(0xffcde5f8), width: 1.3),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(21),
          borderSide: const BorderSide(color: Color(0xffdce8f1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(21),
          borderSide: const BorderSide(color: AppTheme.deepBlue, width: 1.8),
        ),
      );

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<MobileOrderBloc, MobileOrderState>(
    buildWhen: (previous, current) =>
        previous.status != current.status || previous.error != current.error,
    builder: (context, state) {
      final busy = state.status == MobileOrderStatus.authenticating;
      final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
      return Scaffold(
        body: WorkspaceBackdrop(
          child: CustomPaint(
            painter: const _LoginWaves(),
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, size) => SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 26,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (size.maxHeight - 52).clamp(
                        0,
                        double.infinity,
                      ),
                    ),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 460),
                        child: WorkspaceEntrance(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(
                                child: Container(
                                  width: keyboard ? 62 : 90,
                                  height: keyboard ? 62 : 90,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Color(0xff00b4ed),
                                        Color(0xff0068ee),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(24),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x29217ed2),
                                        blurRadius: 20,
                                        offset: Offset(0, 8),
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    Icons.qr_code_scanner_rounded,
                                    size: keyboard ? 36 : 54,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              SizedBox(height: keyboard ? 16 : 24),
                              Text(
                                'Store Picking',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Roboto',
                                  color: workspaceNavy,
                                  fontSize: keyboard ? 30 : 36,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -.9,
                                ),
                              ),
                              const SizedBox(height: 10),
                              const Text(
                                'Scan and confirm branch orders clearly.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Roboto',
                                  color: workspaceMuted,
                                  fontSize: 16,
                                  height: 1.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Center(
                                child: Container(
                                  width: 42,
                                  height: 4,
                                  decoration: BoxDecoration(
                                    color: const Color(0xff008ff3),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                              SizedBox(height: keyboard ? 24 : 30),
                              Container(
                                padding: const EdgeInsets.all(24),
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [Colors.white, Color(0xfffafdff)],
                                  ),
                                  borderRadius: BorderRadius.circular(28),
                                  border: Border.all(
                                    color: const Color(0xffe0ecf7),
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x1b318dbb),
                                      blurRadius: 28,
                                      offset: Offset(0, 12),
                                    ),
                                  ],
                                ),
                                child: AutofillGroup(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const Text(
                                        'Login',
                                        style: TextStyle(
                                          fontFamily: 'Roboto',
                                          fontSize: 28,
                                          fontWeight: FontWeight.w800,
                                          color: workspaceNavy,
                                        ),
                                      ),
                                      const SizedBox(height: 24),
                                      TextField(
                                        key: const ValueKey('login-email'),
                                        controller: email,
                                        enabled: !busy,
                                        keyboardType:
                                            TextInputType.emailAddress,
                                        textInputAction: TextInputAction.next,
                                        autofillHints: const [
                                          AutofillHints.username,
                                        ],
                                        autocorrect: false,
                                        onSubmitted: (_) =>
                                            passwordFocus.requestFocus(),
                                        style: const TextStyle(
                                          color: workspaceNavy,
                                          fontSize: 17,
                                        ),
                                        decoration: field(
                                          'Email',
                                          Icons.mail_outline_rounded,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      TextField(
                                        key: const ValueKey('login-password'),
                                        controller: password,
                                        focusNode: passwordFocus,
                                        enabled: !busy,
                                        obscureText: hidePassword,
                                        textInputAction: TextInputAction.done,
                                        autofillHints: const [
                                          AutofillHints.password,
                                        ],
                                        autocorrect: false,
                                        enableSuggestions: false,
                                        onSubmitted: (_) => submit(),
                                        style: const TextStyle(
                                          color: workspaceNavy,
                                          fontSize: 17,
                                        ),
                                        decoration: field(
                                          'Password',
                                          Icons.lock_outline_rounded,
                                          suffix: IconButton(
                                            tooltip: hidePassword
                                                ? 'Show password'
                                                : 'Hide password',
                                            onPressed: busy
                                                ? null
                                                : () => setState(
                                                    () => hidePassword =
                                                        !hidePassword,
                                                  ),
                                            icon: Icon(
                                              hidePassword
                                                  ? Icons
                                                        .visibility_off_outlined
                                                  : Icons.visibility_outlined,
                                              color: workspaceMuted,
                                              size: 24,
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 24),
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: const LinearGradient(
                                            colors: [
                                              Color(0xff00aceb),
                                              Color(0xff006ded),
                                            ],
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            21,
                                          ),
                                          boxShadow: const [
                                            BoxShadow(
                                              color: Color(0x1d007edf),
                                              blurRadius: 15,
                                              offset: Offset(0, 6),
                                            ),
                                          ],
                                        ),
                                        child: FilledButton.icon(
                                          key: const ValueKey('login-submit'),
                                          onPressed: busy ? null : submit,
                                          style: FilledButton.styleFrom(
                                            backgroundColor: Colors.transparent,
                                            disabledBackgroundColor:
                                                const Color(0x30000000),
                                            foregroundColor: Colors.white,
                                            disabledForegroundColor:
                                                Colors.white,
                                            shadowColor: Colors.transparent,
                                            elevation: 0,
                                            side: BorderSide.none,
                                            minimumSize: const Size(
                                              double.infinity,
                                              58,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 18,
                                              vertical: 17,
                                            ),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(21),
                                            ),
                                            textStyle: const TextStyle(
                                              fontFamily: 'Roboto',
                                              fontSize: 19,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          icon: busy
                                              ? const SizedBox(
                                                  width: 22,
                                                  height: 22,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2.4,
                                                        color: Colors.white,
                                                      ),
                                                )
                                              : const Icon(
                                                  Icons.login_rounded,
                                                  size: 25,
                                                ),
                                          label: Text(
                                            busy ? 'Checking...' : 'Login',
                                          ),
                                        ),
                                      ),
                                      if (state.status ==
                                              MobileOrderStatus
                                                  .unauthenticated &&
                                          state.error.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 18,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.all(14),
                                            decoration: BoxDecoration(
                                              color: const Color(0xfffff0f0),
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                              border: Border.all(
                                                color: const Color(0xffffd4d4),
                                              ),
                                            ),
                                            child: Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                const Icon(
                                                  Icons.error_outline,
                                                  color: Color(0xffb3261e),
                                                  size: 22,
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Text(
                                                    state.error,
                                                    style: const TextStyle(
                                                      fontFamily: 'Roboto',
                                                      color: Color(0xffb3261e),
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      height: 1.4,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _LoginWaves extends CustomPainter {
  const _LoginWaves();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    for (var i = 0; i < 2; i++) {
      final top = Path()
        ..moveTo(w * (.55 + i * .16), 0)
        ..cubicTo(w * .8, h * .12, w * .77, h * .08, w, h * (.16 - i * .05))
        ..lineTo(w, 0)
        ..close();
      canvas.drawPath(
        top,
        Paint()
          ..color = const Color(0xff55bbf6).withValues(alpha: .08 + i * .04),
      );
      final bottom = Path()
        ..moveTo(0, h * (.89 + i * .03))
        ..cubicTo(w * .25, h * .82, w * .35, h * 1.09, w, h * (.88 + i * .04))
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(
        bottom,
        Paint()
          ..color = const Color(0xff61c3ff).withValues(alpha: .10 + i * .06),
      );
    }
  }

  @override
  bool shouldRepaint(_LoginWaves old) => false;
}
