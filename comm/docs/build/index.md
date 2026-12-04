# Building Thunderbird

This document currently supplements [Building Thunderbird on DTN](https://developer.thunderbird.net/thunderbird-development/building-thunderbird).

## Branding

Thunderbird has multiple sets of “branding” that are used to hold channel-specific
things such as:
  * Logos and other iconography
  * Product names (eg: “Mozilla Thunderbird”, “Mozilla Thunderbird Beta”)
  * Channel-specific preferences (eg: app.update.interval)

Brandings are stored in the [branding subdirectory](https://searchfox.org/comm-central/source/mail/branding)
and map to builds as follows:

  - "thunderbird" is used for Release builds
  - "tb_beta" is used for Beta builds
  - "nightly" is used for Nightly and unofficial builds

When building with official branding[^1], the appropriate branding directory
will be set automatically based on:

  - If `--enable-update-channel` is set to "release" or "beta", branding
    is set to "thunderbird" or "tb_beta" respectively.
  - If `--enable-update-channel` is unset (MOZ_UPDATE_CHANNEL="default"), branding
    is determined by the content of [version_display.txt](https://searchfox.org/comm-central/source/mail/config/version_display.txt).
    - If a "beta" version is found, based on the version ending in "b*n*", "tb_beta"
      branding is used.
    - If an "alpha" version is found, ending in "a*1*", "nightly" branding is used.
    - Otherwise "thunderbird" branding is used.
  - In the event the above does not work out, branding will default to "nightly".

### Verifying

To save some time, after running `mach configure`, view `config.status`, found in
the build objdir. "MOZ_BRANDING_DIRECTORY" will refer to the actual branding
directory being used, "MOZ_OFFICIAL_BRANDING" will be "1" if official branding
is being used, and "THUNDERBIRD_OFFICIAL_BRANDING" will be set to what configure
auto-detection found.

"THUNDERBIRD_OFFICIAL_BRANDING" is only used when the official branding build
flag is set[^1].

[^1]: - This flag is intentionally undocumented due to trademark and distribution
requirements. See [the policy](https://www.mozilla.org/en-US/foundation/trademarks/distribution-policy/).
