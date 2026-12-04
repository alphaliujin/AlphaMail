/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, you can obtain one at http://mozilla.org/MPL/2.0/. */

"use strict";

const { startAxeMutationObserver } = ChromeUtils.importESModule(
  "resource://testing-common/mail/AxeHelpers.sys.mjs"
);

const tabmail = document.getElementById("tabmail");
let browser;
let subview;
let realName;
let manualConfigButton;
let setupButton;
let email;

add_setup(async function () {
  const tab = tabmail.openTab("contentTab", {
    url: "chrome://mochitests/content/browser/comm/mail/components/accountcreation/test/browser/files/accountHubEmailAutoForm.xhtml",
  });

  await BrowserTestUtils.browserLoaded(tab.browser);
  tab.browser.focus();
  browser = tab.browser;
  subview = tab.browser.contentWindow.document.querySelector("email-auto-form");
  realName = subview.querySelector("#realName");
  email = subview.querySelector("#email");
  manualConfigButton = subview.querySelector("#manualConfiguration");
  setupButton = subview.querySelector(".account-hub-mail-setup-button");

  await setAccountHubStepTitle(subview, "account-hub-email-setup-header");
  await translateAccountHubStep(subview);

  const axeWatcher = await startAxeMutationObserver(tab.browser, {
    autoFinish: false,
    message: "Account Hub should have no accessibility violations",
    specialPowers: SpecialPowers,
  });

  registerCleanupFunction(async () => {
    await axeWatcher.finish();
    tabmail.closeOtherTabs(tabmail.tabInfo[0]);
  });
});

add_task(async function test_setState() {
  subview.setState();
  let userName = "";

  if ("@mozilla.org/userinfo;1" in Cc) {
    userName = Cc["@mozilla.org/userinfo;1"].getService(
      Ci.nsIUserInfo
    ).fullname;
  }

  Assert.equal(
    setupButton,
    subview.ownerDocument.activeElement,
    "First setup option should be focused before a type is selected"
  );

  Assert.equal(realName.value, userName, "Name input value should be correct");
  Assert.equal(email.value, "", "Email input value should be empty");
  Assert.equal(
    email.ariaInvalid,
    "false",
    "Empty email input should not show an error on initial render"
  );
  Assert.ok(
    BrowserTestUtils.isHidden(subview.querySelector("#emailWarning")),
    "Empty email input should not show a warning icon on initial render"
  );
});

add_task(async function test_resetState() {
  realName.value = "Name";
  email.value = "email@test.email";

  const invalidUpdatedInput = BrowserTestUtils.waitForEvent(
    subview,
    "config-updated"
  );

  subview.resetState();

  const inValid = await invalidUpdatedInput;
  let userName = "";

  if ("@mozilla.org/userinfo;1" in Cc) {
    userName = Cc["@mozilla.org/userinfo;1"].getService(
      Ci.nsIUserInfo
    ).fullname;
  }

  Assert.equal(realName.value, userName, "Name input value should be correct");
  Assert.equal(email.value, "", "Email input value should be empty");
  Assert.equal(
    email.ariaInvalid,
    "false",
    "Empty email input should not show an error after reset"
  );
  Assert.ok(
    BrowserTestUtils.isHidden(subview.querySelector("#emailWarning")),
    "Empty email input should not show a warning icon after reset"
  );

  Assert.ok(
    !inValid.detail.completed,
    "Event should indicate the form is not complete"
  );
});

add_task(async function test_checkValidEmailForm() {
  subview.resetState();
  setupButton.click();
  const localPart = subview.querySelector("#emailLocalPart");
  const domainSelect = subview.querySelector("#emailDomain");
  Assert.equal(
    domainSelect.value,
    "nsfocus.com",
    "NSFOCUS should default to nsfocus.com"
  );

  realName.value = "";
  localPart.value = "";
  localPart.dispatchEvent(new Event("input", { bubbles: true }));
  Assert.ok(
    BrowserTestUtils.isHidden(manualConfigButton),
    "Manual config button should be hidden without a complete address"
  );

  localPart.value = "test";
  localPart.dispatchEvent(new Event("input", { bubbles: true }));
  Assert.equal(
    email.value,
    "test@nsfocus.com",
    "Username and domain should build the email address"
  );

  realName.value = "Test Name";
  const validUpdatedInput = BrowserTestUtils.waitForEvent(
    subview,
    "config-updated"
  );
  subview.checkValidEmailForm();

  const validUpdatedEvent = await validUpdatedInput;
  Assert.ok(
    validUpdatedEvent.detail.completed,
    "Event should indicate the form is complete"
  );
  Assert.ok(
    BrowserTestUtils.isVisible(manualConfigButton),
    "Manual config button should be visible"
  );

  subview.resetState();
});

add_task(function test_captureState() {
  setupButton.click();
  realName.value = "Test";
  email.value = "test@test.com";
  subview.checkValidEmailForm();

  Assert.deepEqual(
    subview.captureState(),
    {
      realName: "Test",
      email: "test@test.com",
      setupType: "external",
    },
    "Should get the entered data in the captured state"
  );
  subview.resetState();
});

add_task(function test_icloudDomainOptions() {
  subview.resetState();
  const icloudButton = subview.querySelector('[data-setup-type="icloud"]');
  icloudButton.click();
  const icloudDomain = subview.querySelector("#emailDomain");
  const icloudLocal = subview.querySelector("#emailLocalPart");
  Assert.ok(
    BrowserTestUtils.isVisible(icloudDomain),
    "iCloud domain selector should be visible"
  );
  Assert.deepEqual(
    [...icloudDomain.options].map(option => option.value),
    ["icloud.com", "me.com"],
    "iCloud should offer icloud.com and me.com"
  );
  Assert.equal(
    icloudDomain.value,
    "icloud.com",
    "iCloud should default to icloud.com"
  );

  icloudLocal.value = "tester";
  icloudLocal.dispatchEvent(new Event("input", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@icloud.com",
    "iCloud username and default domain should build the address"
  );

  icloudDomain.value = "me.com";
  icloudDomain.dispatchEvent(new Event("change", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@me.com",
    "Selecting me.com should update the email domain"
  );
  Assert.equal(
    subview.captureState().setupType,
    "icloud",
    "Both iCloud domains should use the iCloud setup"
  );

  subview.resetState();
});

add_task(function test_microsoftDomainOptions() {
  subview.resetState();
  const microsoftButton = subview.querySelector('[data-setup-type="microsoft"]');
  microsoftButton.click();
  const microsoftDomain = subview.querySelector("#emailDomain");
  const microsoftLocal = subview.querySelector("#emailLocalPart");
  Assert.ok(
    BrowserTestUtils.isVisible(microsoftDomain),
    "Microsoft domain selector should be visible"
  );
  Assert.deepEqual(
    [...microsoftDomain.options].map(option => option.value),
    ["outlook.com", "hotmail.com"],
    "Microsoft should offer outlook.com and hotmail.com"
  );
  Assert.equal(
    microsoftDomain.value,
    "outlook.com",
    "Microsoft should default to outlook.com"
  );

  microsoftLocal.value = "tester";
  microsoftLocal.dispatchEvent(new Event("input", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@outlook.com",
    "Microsoft username and default domain should build the address"
  );

  microsoftDomain.value = "hotmail.com";
  microsoftDomain.dispatchEvent(new Event("change", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@hotmail.com",
    "Selecting hotmail.com should update the email domain"
  );
  Assert.equal(
    subview.captureState().setupType,
    "microsoft",
    "Both Microsoft domains should use the Microsoft setup"
  );

  subview.resetState();
});

add_task(function test_additionalProviderDomains() {
  const cases = [
    { flow: "gmail", domains: ["gmail.com"], setupType: "gmail" },
    {
      flow: "netease",
      domains: ["163.com", "126.com", "yeah.net"],
      setupType: "netease",
    },
    { flow: "cmcc", domains: ["139.com"], setupType: "cmcc139" },
    { flow: "ctc", domains: ["189.cn"], setupType: "ctc189" },
    { flow: "unicom", domains: ["wo.cn"], setupType: "unicomWo" },
    { flow: "sina", domains: ["sina.com"], setupType: "sina" },
    { flow: "sohu", domains: ["sohu.com"], setupType: "sohu" },
    { flow: "aliyun", domains: ["aliyun.com"], setupType: "aliyun" },
  ];

  for (const { flow, domains, setupType } of cases) {
    subview.resetState();
    subview.querySelector(`[data-setup-type="${flow}"]`).click();
    Assert.deepEqual(
      [...subview.querySelector("#emailDomain").options].map(
        option => option.value
      ),
      domains,
      `${flow} should offer the expected domains`
    );
    Assert.equal(
      subview.captureState().setupType,
      setupType,
      `${flow} should use the expected setup type`
    );
  }
  subview.resetState();
});

add_task(function test_disabled() {
  Assert.ok(!realName.disabled, "Name input should start enabled");
  Assert.ok(!email.disabled, "Email input should start enabled");
  Assert.ok(
    !manualConfigButton.disabled,
    "Manual config button should start enabled"
  );
  Assert.ok(
    !setupButton.disabled,
    "Mail setup option should start enabled"
  );

  subview.disabled = true;

  Assert.ok(realName.disabled, "Name input should be disabled");
  Assert.ok(email.disabled, "Email input should be disabled");
  Assert.ok(
    manualConfigButton.disabled,
    "Manual config button should be disabled"
  );
  Assert.ok(
    setupButton.disabled,
    "Mail setup option should be disabled"
  );

  subview.disabled = false;

  Assert.ok(!realName.disabled, "Name input should be enabled again");
  Assert.ok(!email.disabled, "Email input should be enabled again");
  Assert.ok(
    !manualConfigButton.disabled,
    "Manual config button should be enabled again"
  );
  Assert.ok(
    !setupButton.disabled,
    "Mail setup option should be enabled again"
  );
});

add_task(async function test_manualConfigEvent() {
  setupButton.click();
  realName.value = "Test";
  email.value = "test@test.com";
  subview.checkValidEmailForm();

  Assert.ok(
    BrowserTestUtils.isVisible(manualConfigButton),
    "Manual config button should be visible"
  );
  const editConfigurationEvent = BrowserTestUtils.waitForEvent(
    subview,
    "edit-configuration"
  );

  EventUtils.synthesizeMouseAtCenter(
    manualConfigButton,
    {},
    subview.documentGlobal
  );

  await editConfigurationEvent;
});

add_task(async function test_mailSetupOptions() {
  subview.resetState();
  const setupHeader = subview.querySelector(".account-hub-mail-setup-header");
  Assert.ok(
    BrowserTestUtils.isVisible(setupHeader),
    "Mail setup options should be visible"
  );
  Assert.equal(
    setupHeader.slot,
    "",
    "The mail setup options should not be a separate step body slot item"
  );
  Assert.ok(
    subview.querySelector("#autoConfigEmailForm").contains(setupHeader),
    "The mail setup options should render inside the email form"
  );

  const formFields = subview.querySelector(".email-account-form-fields");
  Assert.ok(
    BrowserTestUtils.isVisible(formFields),
    "Account fields should be visible initially"
  );

  const nsfocusButton = subview.querySelector('[data-setup-type="nsfocus"]');
  const qqButton = subview.querySelector('[data-setup-type="qq"]');
  nsfocusButton.click();

  Assert.ok(
    BrowserTestUtils.isVisible(formFields),
    "Account fields should stay visible after a setup type is selected"
  );
  Assert.equal(
    nsfocusButton.getAttribute("aria-pressed"),
    "true",
    "Selected setup option should be pressed"
  );
  Assert.equal(
    qqButton.getAttribute("aria-pressed"),
    "false",
    "Unselected setup option should not be pressed"
  );

  const domainSelect = subview.querySelector("#emailDomain");
  Assert.deepEqual(
    [...domainSelect.options].map(option => option.value),
    ["nsfocus.com", "intra.nsfocus.com"],
    "NSFOCUS should offer both domains"
  );
  Assert.equal(
    domainSelect.value,
    "nsfocus.com",
    "NSFOCUS should default to nsfocus.com"
  );
  Assert.equal(
    subview.captureState().setupType,
    "external",
    "nsfocus.com should use the external setup"
  );

  domainSelect.value = "intra.nsfocus.com";
  domainSelect.dispatchEvent(new Event("change", { bubbles: true }));
  Assert.equal(
    subview.captureState().setupType,
    "internal",
    "intra.nsfocus.com should use the internal setup"
  );

  Assert.equal(
    subview
      .querySelector(".account-hub-email-setup-title")
      .getAttribute("data-l10n-id"),
    "account-hub-email-setup-header",
    "The add email address form title should remain visible"
  );
  Assert.ok(
    BrowserTestUtils.isHidden(
      subview.shadowRoot
        .querySelector("account-hub-header")
        .shadowRoot.querySelector("#accountHubHeaderTitle")
    ),
    "The header title should be hidden when the setup options are shown"
  );

  subview.resetState();
});

add_task(function test_qqDomainOptions() {
  subview.resetState();
  const qqButton = subview.querySelector('[data-setup-type="qq"]');
  qqButton.click();
  const qqDomain = subview.querySelector("#emailDomain");
  const qqLocal = subview.querySelector("#emailLocalPart");
  Assert.ok(
    BrowserTestUtils.isVisible(qqDomain),
    "QQ domain selector should be visible"
  );
  Assert.ok(
    BrowserTestUtils.isVisible(qqLocal),
    "QQ username input should be visible"
  );
  Assert.deepEqual(
    [...qqDomain.options].map(option => option.value),
    ["qq.com", "foxmail.com", "vip.qq.com"],
    "QQ should offer all supported domains"
  );

  qqLocal.value = "tester";
  qqLocal.dispatchEvent(new Event("input", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@qq.com",
    "QQ username and default domain should build the address"
  );

  qqDomain.value = "foxmail.com";
  qqDomain.dispatchEvent(new Event("change", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@foxmail.com",
    "Selecting foxmail.com should update the email domain"
  );

  qqDomain.value = "vip.qq.com";
  qqDomain.dispatchEvent(new Event("change", { bubbles: true }));
  Assert.equal(
    subview.querySelector("#email").value,
    "tester@vip.qq.com",
    "Selecting vip.qq.com should update the email domain"
  );

  subview.resetState();
});
