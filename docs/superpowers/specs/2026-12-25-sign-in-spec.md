# Sign-in screen

Before this, a lost login could only be restored by running Pulse from Xcode. This adds the smallest way back in. It takes the sign-in part of the parked [auth and onboarding draft](2026-05-31-auth-onboarding-spec.md) and leaves the rest parked.

## Behaviour
- With no login, or one the server has refused, the sign-in screen replaces the tabs.
- Sign-in takes the email and password of the existing Supabase account. Nothing in the app can create an account, because a second one would look like lost training history.
- Without a connection, a stored login still counts. Pulse opens as before in a gym with no signal.
- Server trouble and rate limits also keep the stored login.
- A login that ends mid-workout doesn't interrupt the workout. If the phone no longer knows whose workout it is, the sign-in screen says that the workout is still there, and signing in returns to it.
- Signing in loads settings, sends waiting workouts and offers an unfinished one, as a launch does. Workouts are still kept per account.
- A failed try keeps what was typed and says whether the details, the connection, too many tries or the server was the cause.
- The login is checked at launch, when the app comes to the front, and when the Supabase client drops it.

## Left out
Creating accounts, first-time setup, signing out, resetting a password, Sign in with Apple, and email links or codes. Apple and email sign-in need setup in the Supabase dashboard, and Apple sign-in can create a second account.
