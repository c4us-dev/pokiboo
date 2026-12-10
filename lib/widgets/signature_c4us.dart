import 'package:flutter/material.dart';
import 'package:pokiboo/theme/app_theme.dart';

/// Signature de l'éditeur : « Une solution » + logo C4US.
class SignatureC4us extends StatelessWidget {
  final double hauteurLogo;
  const SignatureC4us({super.key, this.hauteurLogo = 22});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: "Une solution C4US",
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Text("Une solution",
              style: TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w500)),
          const SizedBox(width: 8),
          Image.asset('assets/images/c4us_logo.png', height: hauteurLogo, filterQuality: FilterQuality.medium),
        ],
      ),
    );
  }
}
