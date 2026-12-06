/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

// Default UI language for AlphaMail.
pref("intl.locale.requested", "zh-CN");

// NSFOCUS intranet mail setup preset.
pref(
  "mail.alphamail.setup.internal.emailDomain",
  "intra.nsfocus.com"
);
pref(
  "mail.alphamail.setup.internal.incoming.hostname",
  "mail.intra.nsfocus.com"
);
pref("mail.alphamail.setup.internal.incoming.type", "pop3");
pref("mail.alphamail.setup.internal.incoming.port", 995);
pref("mail.alphamail.setup.internal.incoming.socketType", 3);
pref("mail.alphamail.setup.internal.incoming.auth", 3);
pref(
  "mail.alphamail.setup.internal.outgoing.hostname",
  "mail.intra.nsfocus.com"
);
pref("mail.alphamail.setup.internal.outgoing.type", "smtp");
pref("mail.alphamail.setup.internal.outgoing.port", 465);
pref("mail.alphamail.setup.internal.outgoing.socketType", 3);
pref("mail.alphamail.setup.internal.outgoing.auth", 3);

// NSFOCUS external mail setup preset (dynamic password).
pref("mail.alphamail.setup.external.emailDomain", "nsfocus.com");
pref(
  "mail.alphamail.setup.external.incoming.hostname",
  "mail.nsfocus.com"
);
pref("mail.alphamail.setup.external.incoming.type", "pop3");
pref("mail.alphamail.setup.external.incoming.port", 995);
pref("mail.alphamail.setup.external.incoming.socketType", 3);
pref("mail.alphamail.setup.external.incoming.auth", 3);
pref(
  "mail.alphamail.setup.external.outgoing.hostname",
  "mail.nsfocus.com"
);
pref("mail.alphamail.setup.external.outgoing.type", "smtp");
pref("mail.alphamail.setup.external.outgoing.port", 465);
pref("mail.alphamail.setup.external.outgoing.socketType", 3);
pref("mail.alphamail.setup.external.outgoing.auth", 3);

// Username used for authentication. The external mail server expects only
// the part before the @; the internal server uses the full email address.
pref("mail.alphamail.setup.internal.username", "%EMAILADDRESS%");
pref("mail.alphamail.setup.external.username", "%EMAILLOCALPART%");

// Default account names shown in the folder pane.
pref("mail.alphamail.setup.internal.accountName", "绿盟内网邮箱");
pref("mail.alphamail.setup.external.accountName", "绿盟外网邮箱");

// QQ Mail setup uses autodiscovery. @foxmail.com and @vip.qq.com can be
// entered directly as the email domain.
pref("mail.alphamail.setup.qq.emailDomain", "qq.com");

// Whether to check for new messages automatically at a fixed interval.
pref("mail.alphamail.setup.internal.checkForNewMail", true);
pref("mail.alphamail.setup.external.checkForNewMail", false);

// China Mobile 139 Mail preset.
pref("mail.alphamail.setup.cmcc139.emailDomain", "139.com");
pref("mail.alphamail.setup.cmcc139.incoming.hostname", "imap.139.com");
pref("mail.alphamail.setup.cmcc139.incoming.type", "imap");
pref("mail.alphamail.setup.cmcc139.incoming.port", 993);
pref("mail.alphamail.setup.cmcc139.outgoing.hostname", "smtp.139.com");
pref("mail.alphamail.setup.cmcc139.outgoing.type", "smtp");
pref("mail.alphamail.setup.cmcc139.outgoing.port", 465);
pref("mail.alphamail.setup.cmcc139.outgoing.socketType", 3);
pref("mail.alphamail.setup.cmcc139.accountName", "移动邮箱");

// China Telecom 189 Mail preset.
pref("mail.alphamail.setup.ctc189.emailDomain", "189.cn");
pref("mail.alphamail.setup.ctc189.incoming.hostname", "imap.189.cn");
pref("mail.alphamail.setup.ctc189.incoming.type", "imap");
pref("mail.alphamail.setup.ctc189.incoming.port", 993);
pref("mail.alphamail.setup.ctc189.outgoing.hostname", "smtp.189.cn");
pref("mail.alphamail.setup.ctc189.outgoing.type", "smtp");
pref("mail.alphamail.setup.ctc189.outgoing.port", 465);
pref("mail.alphamail.setup.ctc189.outgoing.socketType", 3);
pref("mail.alphamail.setup.ctc189.accountName", "电信邮箱");

// China Unicom Wo Mail preset.
pref("mail.alphamail.setup.unicomWo.emailDomain", "wo.cn");
pref("mail.alphamail.setup.unicomWo.incoming.hostname", "imap.wo.cn");
pref("mail.alphamail.setup.unicomWo.incoming.type", "imap");
pref("mail.alphamail.setup.unicomWo.incoming.port", 993);
pref("mail.alphamail.setup.unicomWo.outgoing.hostname", "smtp.wo.cn");
pref("mail.alphamail.setup.unicomWo.outgoing.type", "smtp");
pref("mail.alphamail.setup.unicomWo.outgoing.port", 465);
pref("mail.alphamail.setup.unicomWo.outgoing.socketType", 3);
pref("mail.alphamail.setup.unicomWo.accountName", "联通邮箱");

// Sina Mail preset.
pref("mail.alphamail.setup.sina.emailDomain", "sina.com");
pref("mail.alphamail.setup.sina.incoming.hostname", "imap.sina.com");
pref("mail.alphamail.setup.sina.incoming.type", "imap");
pref("mail.alphamail.setup.sina.incoming.port", 993);
pref("mail.alphamail.setup.sina.outgoing.hostname", "smtp.sina.com");
pref("mail.alphamail.setup.sina.outgoing.type", "smtp");
pref("mail.alphamail.setup.sina.outgoing.port", 465);
pref("mail.alphamail.setup.sina.outgoing.socketType", 3);
pref("mail.alphamail.setup.sina.accountName", "新浪邮箱");

// Sohu Mail preset.
pref("mail.alphamail.setup.sohu.emailDomain", "sohu.com");
pref("mail.alphamail.setup.sohu.incoming.hostname", "imap.sohu.com");
pref("mail.alphamail.setup.sohu.incoming.type", "imap");
pref("mail.alphamail.setup.sohu.incoming.port", 993);
pref("mail.alphamail.setup.sohu.outgoing.hostname", "smtp.sohu.com");
pref("mail.alphamail.setup.sohu.outgoing.type", "smtp");
pref("mail.alphamail.setup.sohu.outgoing.port", 465);
pref("mail.alphamail.setup.sohu.outgoing.socketType", 3);
pref("mail.alphamail.setup.sohu.accountName", "搜狐邮箱");

// Aliyun Mail preset.
pref("mail.alphamail.setup.aliyun.emailDomain", "aliyun.com");
pref("mail.alphamail.setup.aliyun.incoming.hostname", "imap.aliyun.com");
pref("mail.alphamail.setup.aliyun.incoming.type", "imap");
pref("mail.alphamail.setup.aliyun.incoming.port", 993);
pref("mail.alphamail.setup.aliyun.outgoing.hostname", "smtp.aliyun.com");
pref("mail.alphamail.setup.aliyun.outgoing.type", "smtp");
pref("mail.alphamail.setup.aliyun.outgoing.port", 465);
pref("mail.alphamail.setup.aliyun.outgoing.socketType", 3);
pref("mail.alphamail.setup.aliyun.accountName", "阿里云邮箱");

// Gmail and NetEase Mail (163.com, 126.com, yeah.net) use autodiscovery.
pref("mail.alphamail.setup.gmail.emailDomain", "gmail.com");
pref("mail.alphamail.setup.netease.emailDomain", "163.com");

// Default start page
pref("mailnews.start_page.url", "about:blank");

// start page override to load after an update
// pref("mailnews.start_page.override_url", "https://live.thunderbird.net/%APP%/whatsnew?locale=%LOCALE%&version=%VERSION%&channel=%CHANNEL%&os=%OS%&buildid=%APPBUILDID%&oldversion=%OLD_VERSION%");
// Leave blank per bug 1695529 until the website has a proper "Thunderbird Daily" landing page
pref("mailnews.start_page.override_url", "");

// There's no Thunderbird Daily specific page or release notes
// URL user can browse to manually if for some reason all update installation
// attempts fail.
pref("app.update.url.manual", "https://www.thunderbird.net/");
// A default value for the "More information about this update" link
// supplied in the "An update is available" page of the update wizard.
pref("app.update.url.details", "https://www.thunderbird.net/");

// Interval: Time between checks for a new version (in seconds)
// nightly=1 hour, official=24 hours
pref("app.update.interval", 3600);

// Give the user x seconds to react before showing the big UI. nightly=1 hour
pref("app.update.promptWaitTime", 3600);

// The number of days a binary is permitted to be old
// without checking for an update.  This assumes that
// app.update.checkInstallTime is true.
pref("app.update.checkInstallTime.days", 2);

// Give the user x seconds to reboot before showing a badge on the hamburger
// button. default=immediately
pref("app.update.badgeWaitTime", 0);

pref("app.vendorURL", "https://www.thunderbird.net/%LOCALE%/");

// In-app notification server endpoint
pref(
  "mail.inappnotifications.url",
  "https://notifications.thunderbird.net/%IAN_SCHEMA_VERSION%/notifications.json"
);

// Performance defaults
pref("mail.sessionstore.restore_only_mail_tabs", true);
pref("mailnews.start_page.enabled", false);
pref("app.update.auto", false);
pref("app.update.background.scheduling.enabled", false);
pref("browser.region.network.url", "");
pref("datareporting.healthreport.uploadEnabled", false);
pref("toolkit.telemetry.enabled", false);
pref("app.shield.optoutstudies.enabled", false);
pref("nimbus.rollouts.enabled", false);
pref("mail.inappnotifications.enabled", false);
pref("mail.server.default.check_time", 30);

// Account setup hardening: never fetch autoconfig or probe servers over a
// channel an active attacker could force to plaintext.
pref("mailnews.auto_config.fetchFromISP.sslOnly", true);
pref("mailnews.auto_config.guess.sslOnly", true);
