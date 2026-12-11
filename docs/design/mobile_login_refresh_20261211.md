# Mobile login visual direction

Visual thesis: a bright blue pharmacy login with navy typography, a softly raised
white form and static blue waves, matching the supplied Store Picking reference.

Content plan: scanner mark, Store Picking title and one short sentence; Email and
Password in one form surface; a single full-width blue Login action. Keep errors
readable beside the form and the login progress state explicit.

Interaction thesis: reduced-motion-aware entry, Material button feedback and an
accessible Show/Hide password control. Keyboard Next moves to Password; Done uses
the existing login event. Preserve credentials and focus when the keyboard opens.

Reuse the existing authentication flow, trimmed email and unchanged password.
No credential persistence, server change, Release/APK or Git publication is part
of this design-only request.

Implemented: centered scanner mark/title, pale blue native wave background, white
raised form, large icon-led fields and blue Login button. Password visibility has
explicit Show/Hide tooltips; busy/error states remain clear. No auth repository,
account storage or request payload changes.

All 112 mobile tests passed, including keyboard Next/Done, exact email/password
submission, password visibility/privacy, busy controls, error recovery and a
320x568 large-text/keyboard layout. Focused analysis passed and the 390x844 login
golden was visually inspected. Evidence: outputs/mobile_login_refresh_20261211_*.log
and mobile_order_picking/test/goldens/store_picking_login.png. No physical-device
sign-in was performed. The original design task did not build or publish an APK;
previously delivered 1.0.8+9 does not include this subsequent login-screen change.
The user then requested publication and Release 1.0.9+10; see
`docs/mobile_release_1_0_9_20261211.md` for delivery and actual package validation.
