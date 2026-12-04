/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

"use strict";

const { DNS } = ChromeUtils.importESModule("resource:///modules/DNS.sys.mjs");

const PREF_NAME = "mailnews.auto_config_url";
const MANUAL_CONFIG_PREF = "mail.accounthub.manualconfig.enabled";

const _srv = DNS.srv;
const _txt = DNS.txt;

DNS.srv = function (name) {
  if (["_carddavs._tcp.localhost", "_carddavs._tcp.imap.test"].includes(name)) {
    return [{ prio: 0, weight: 0, host: "example.org", port: 443 }];
  }
  throw new Error(`Unexpected DNS SRV lookup: ${name}`);
};
DNS.txt = function (name) {
  if (["_carddavs._tcp.localhost", "_carddavs._tcp.imap.test"].includes(name)) {
    return [
      {
        strings: [
          "path=/browser/comm/mail/components/addrbook/test/browser/data/dns.sjs",
        ],
      },
    ];
  }
  throw new Error(`Unexpected DNS TXT lookup: ${name}`);
};

add_setup(async function () {
  // Set the preferences needed for account configuration.
  const url =
    "http://mochi.test:8888/browser/comm/mail/test/browser/account/xml/";
  await SpecialPowers.pushPrefEnv({
    set: [
      [PREF_NAME, url],
      [MANUAL_CONFIG_PREF, false],
    ],
  });
});

registerCleanupFunction(function () {
  DNS.srv = _srv;
  DNS.txt = _txt;
});

/**
 * Answers the password prompts for the DAV servers the SRV records point to.
 * They are on another site than the email address, so the password isn't sent
 * there without asking.
 *
 * @param {string} password - The password to enter.
 * @returns {function(): string[]} Stops answering, and returns the text of
 *   each prompt answered.
 */
function answerPasswordPrompts(password) {
  const prompts = [];
  const observer = {
    observe(win, topic) {
      if (topic != "domwindowopened") {
        return;
      }
      win.addEventListener(
        "load",
        () => {
          if (
            win.location.href != "chrome://global/content/commonDialog.xhtml"
          ) {
            return;
          }
          win.setTimeout(() => {
            prompts.push(win.document.getElementById("infoBody").textContent);
            win.document.getElementById("password1Textbox").value = password;
            win.document.querySelector("dialog").getButton("accept").click();
          });
        },
        { once: true }
      );
    },
  };
  Services.ww.registerNotification(observer);
  return () => {
    Services.ww.unregisterNotification(observer);
    return prompts;
  };
}

add_task(async function test_skip_sync_accounts_load() {
  IMAPServer.open();
  SMTPServer.open();
  const emailUser = {
    name: "John Doe",
    email: "john.doe@imap.test",
    password: "abc12345",
    incomingHost: "testin.imap.test",
    outgoingHost: "testout.imap.test",
  };

  const dialog = await subtest_open_account_hub_dialog();
  await subtest_fill_initial_config_fields(dialog, emailUser);
  const footer = dialog.querySelector("account-hub-footer");
  const footerBack = footer.querySelector("#back");
  const configFoundTemplate = dialog.querySelector("email-config-found");

  await TestUtils.waitForCondition(
    () =>
      BrowserTestUtils.isVisible(configFoundTemplate.querySelector("#imap")),
    "The IMAP config option should be visible."
  );

  // Enter on the selected config should lead to the password template.
  const imapInput = configFoundTemplate.querySelector("#imap input");
  imapInput.focus();
  Assert.equal(
    document.querySelector("account-hub-container").shadowRoot.activeElement,
    imapInput,
    "The selected config should be focused before submitting"
  );
  EventUtils.synthesizeKey("KEY_Enter", {}, window);

  Assert.ok(
    BrowserTestUtils.isHidden(configFoundTemplate),
    "The config found template should be hidden."
  );
  await TestUtils.waitForCondition(
    () =>
      BrowserTestUtils.isVisible(dialog.querySelector("email-password-form")),
    "The email password form should be visible."
  );

  const emailPasswordTemplate = dialog.querySelector("email-password-form");
  await TestUtils.waitForCondition(
    () =>
      BrowserTestUtils.isVisible(
        emailPasswordTemplate.querySelector('input[type="password"]')
      ),
    "The password form input should be visible."
  );
  const passwordInput = emailPasswordTemplate.querySelector(
    'input[type="password"]'
  );

  EventUtils.synthesizeMouseAtCenter(passwordInput, {});

  // Entering the correct password should hide current subview.
  const inputEvent = BrowserTestUtils.waitForEvent(
    passwordInput,
    "input",
    true,
    event => event.target.value === "abc12345"
  );
  EventUtils.sendString("abc12345", window);
  await inputEvent;

  const stopAnsweringPrompts = answerPasswordPrompts("abc12345");
  passwordInput.focus();
  EventUtils.synthesizeKey("KEY_Enter", {}, window);
  await BrowserTestUtils.waitForMutationCondition(
    emailPasswordTemplate,
    {
      attributes: true,
      attributeFilter: ["hidden"],
    },
    () => BrowserTestUtils.isHidden(emailPasswordTemplate)
  );

  // Cancelling here should prevent showing any sync accounts, and move to
  // the success view.
  Assert.ok(
    BrowserTestUtils.isVisible(footerBack),
    "The skip button should be visible."
  );

  EventUtils.synthesizeMouseAtCenter(footerBack, {});

  const imapAccount = await new Promise(resolve => {
    const listener = {
      onServerLoaded() {
        const matchingAccount = MailServices.accounts.accounts.find(
          account => account.identities[0]?.email === emailUser.email
        );
        if (matchingAccount) {
          MailServices.accounts.removeIncomingServerListener(listener);
          resolve(matchingAccount);
        }
      },
      onServerUnloaded() {},
      onServerChanged() {},
    };
    MailServices.accounts.addIncomingServerListener(listener);
    listener.onServerLoaded();
  });

  const successStep = dialog.querySelector("email-added-success");
  await BrowserTestUtils.waitForAttributeRemoval("hidden", successStep);
  stopAnsweringPrompts();

  await subtest_clear_status_bar();
  MailServices.accounts.removeAccount(imapAccount);
  MailServices.outgoingServer.deleteServer(
    MailServices.outgoingServer.servers.find(s => s.key != "smtp1")
  );
  await Services.logins.removeAllLoginsAsync();

  IMAPServer.close();
  SMTPServer.close();
  await subtest_close_account_hub_dialog(dialog, successStep);
});
