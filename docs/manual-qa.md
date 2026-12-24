# Manual QA checklist

Only what the automated tests can't check: real devices, assistive technology and
the deployed app. Go through it before a release. If something here can be
automated, automate it and delete it from this list.

## On a real iPhone and a real Android phone

- [ ] Sign up, sign in, close the app completely and reopen it: still signed in
- [ ] Change the profile picture from the photo library, and also refuse the permission
      once
- [ ] Turn on airplane mode while saving something: an error appears, and trying
      again after reconnecting saves it once
- [ ] Leave the app in the background for an hour, then use it: no surprise sign-out
- [ ] Rotate with a form open and the keyboard up: the text stays, and Save can be
      reached
- [ ] Android: the back button and back gesture close sheets and dialogs first,
      then go back a page
- [ ] Forgot password: the reset link opens in the phone's browser, and the new
      password then works in the app
- [ ] Double-tap Save on a goal, an account and a bulk entry: each is saved once

## Accessibility

- [ ] VoiceOver and TalkBack: sign in, move between tabs, open a goal, add a bulk
      entry, and delete a transaction from its actions menu
- [ ] The same tools read out errors and "saved" messages when they appear
- [ ] Desktop browser with VoiceOver or NVDA: the side menu can be found and used
- [ ] The largest text size on iOS and Android: nothing important is cut off
- [ ] Keyboard only, in a browser: the focused control is always easy to see,
      including on the glass cards
- [ ] Reduce Motion, Increase Contrast and Bold Text are respected
- [ ] Voice Control or Switch Control can press the main buttons

## After deploying

- [ ] Migrations ran before the new version started serving
- [ ] Firestore rules and indexes are deployed, and every index says "Enabled" in
      the console
- [ ] Run the *Post-deploy smoke* workflow read-only, then once with the write
      journey
- [ ] Open a page such as `/#/goals` directly, and refresh it: the same page opens
- [ ] Filter expenses and income by account and by category, and open a goal's
      allocation history. A missing index only fails here, not in the emulator
- [ ] Ask for suggestions once: a real answer from Gemini comes back
- [ ] Reset a password: the email arrives (check spam too), its link opens the
      "Set a New Password" page, and other devices are signed out
- [ ] Sign in from two networks: rate limits count per visitor, not for everyone
      behind the proxy (`DJANGO_NUM_PROXIES`)

- [ ] In the browser's network tab, `main.dart.js` has a `content-encoding` of `br` or
      `gzip` (needs `terraform apply`)
- [ ] Delete a category with expenses from two accounts, and a goal with allocations
      from two accounts: each balance goes back up exactly once

## Once, after the test suites reach `main`

- [ ] Start *Nightly fuzz*, *Nightly load test* and *Security* by hand and check that every job passes.
      GitHub only offers and schedules them from the default branch
