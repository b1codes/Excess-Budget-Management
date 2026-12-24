# Test fonts

The fonts the app downloads at runtime through `google_fonts`, so tests can lay
text out with its real width. Used by `test/helpers/app_fonts.dart`. They are
not listed in any `pubspec.yaml`, so they never ship with the app.

Files are byte-for-byte what `google_fonts` fetches
(`https://fonts.gstatic.com/s/a/<sha256>.ttf`, with the hash from the package
source). The names matter: `google_fonts` looks a bundled font up as
`<Family>-<Weight>.ttf`.

To add a weight, take its hash from `google_fonts`, download the file here
under that naming scheme, and rerun the tests. Don't swap in the variable fonts
from the Google Fonts site: their metrics differ slightly.

Montserrat and Open Sans are licensed under the SIL Open Font License 1.1; see
`Montserrat-OFL.txt` and `OpenSans-OFL.txt`.
