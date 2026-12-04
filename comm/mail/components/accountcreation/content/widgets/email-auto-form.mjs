/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

import { getLazyTemplate } from "moz-src:///comm/mail/base/content/modules/TemplateLoader.mjs";
import templateMarkup from "../../templates/email-auto-form.html" with { type: "text" };
import { AccountHubStep } from "./account-hub-step.mjs";

const SETUP_FLOWS = {
  nsfocus: [
    { domain: "nsfocus.com", setupType: "external" },
    { domain: "intra.nsfocus.com", setupType: "internal" },
  ],
  qq: [
    { domain: "qq.com", setupType: "qq" },
    { domain: "foxmail.com", setupType: "qq" },
    { domain: "vip.qq.com", setupType: "qq" },
  ],
  icloud: [
    { domain: "icloud.com", setupType: "icloud" },
    { domain: "me.com", setupType: "icloud" },
  ],
  microsoft: [
    { domain: "outlook.com", setupType: "microsoft" },
    { domain: "hotmail.com", setupType: "microsoft" },
  ],
  gmail: [{ domain: "gmail.com", setupType: "gmail" }],
  netease: [
    { domain: "163.com", setupType: "netease" },
    { domain: "126.com", setupType: "netease" },
    { domain: "yeah.net", setupType: "netease" },
  ],
  cmcc: [{ domain: "139.com", setupType: "cmcc139" }],
  ctc: [{ domain: "189.cn", setupType: "ctc189" }],
  unicom: [{ domain: "wo.cn", setupType: "unicomWo" }],
  sina: [{ domain: "sina.com", setupType: "sina" }],
  sohu: [{ domain: "sohu.com", setupType: "sohu" }],
  aliyun: [{ domain: "aliyun.com", setupType: "aliyun" }],
};

/**
 * Account Hub Email Auto Form Template
 */
class EmailAutoForm extends AccountHubStep {
  /** @type {DocumentFragment} */
  static template;
  static {
    getLazyTemplate(this, templateMarkup);
  }

  /**
   * The account name field.
   *
   * @type {HTMLInputElement}
   */
  #realName;

  /**
   * The email field.
   *
   * @type {HTMLInputElement}
   */
  #email;

  /**
   * Manual config button.
   *
   * @type {HTMLButtonElement}
   */
  #manualConfigButton;

  /**
   * The setup option buttons.
   *
   * @type {NodeListOf<HTMLButtonElement>}
   */
  #setupButtons;

  /**
   * The email domain selector.
   *
   * @type {HTMLSelectElement}
   */
  #emailDomainSelect;

  /**
   * The email local part input.
   *
   * @type {HTMLInputElement}
   */
  #emailLocalPart;

  /**
   * The original full email input control.
   *
   * @type {HTMLElement}
   */
  #emailInputControl;

  /**
   * The split email input control.
   *
   * @type {HTMLElement}
   */
  #emailSplitInputControl;

  /**
   * The selected setup flow: "nsfocus" or "qq".
   *
   * @type {?string}
   */
  #selectedFlow = null;

  /**
   * The effective setup type: "internal", "external", or "qq".
   *
   * @type {?string}
   */
  #setupType = null;

  /**
   * The current email auto config form inputs.
   *
   * @type {object}
   */
  #currentConfig;

  /**
   * Fields the user has interacted with.
   *
   * @type {WeakSet<HTMLInputElement>}
   */
  #touchedInputs = new WeakSet();

  connectedCallback() {
    if (this.hasConnected) {
      return;
    }
    this.hasConnected = true;

    super.connectedCallback();
    this.showBrandingHeader();

    this.shadowRoot
      .querySelector("account-hub-header")
      .setAttribute("hide-title-on-mail-setup", "");

    const template = this.ownerDocument.importNode(
      EmailAutoForm.template,
      true
    );
    this.appendChild(template);

    this.#realName = this.querySelector("#realName");
    this.#email = this.querySelector("#email");
    this.#manualConfigButton = this.querySelector("#manualConfiguration");
    this.#setupButtons = this.querySelectorAll(
      ".account-hub-mail-setup-button"
    );
    this.#emailInputControl = this.querySelector("#emailInputControl");
    this.#emailSplitInputControl = this.querySelector(
      "#emailSplitInputControl"
    );
    this.#emailDomainSelect = this.querySelector("#emailDomain");
    this.#emailLocalPart = this.querySelector("#emailLocalPart");
    this.#realName.addEventListener("input", this);
    this.#emailLocalPart.addEventListener("input", this);
    this.#emailDomainSelect.addEventListener("change", this);
    this.#manualConfigButton.addEventListener("click", this);
    for (const button of this.#setupButtons) {
      button.addEventListener("click", this);
    }
    this.resetState();
  }

  handleEvent(event) {
    switch (event.type) {
      case "input":
        if (event.currentTarget === this.#emailLocalPart) {
          this.#syncSplitEmail();
        } else {
          this.#touchedInputs.add(event.currentTarget);
          this.checkValidEmailForm({ showErrors: false });
        }
        break;
      case "change":
        if (event.currentTarget === this.#emailDomainSelect) {
          this.#updateSetupTypeFromDomain();
          this.#syncSplitEmail();
        } else {
          this.#touchedInputs.add(event.currentTarget);
          this.checkValidEmailForm({ showErrors: false });
        }
        break;
      case "click":
        if (event.currentTarget.dataset?.setupType) {
          this.#selectSetupFlow(event.currentTarget.dataset.setupType);
        } else if (event.target.id == "manualConfiguration") {
          this.dispatchEvent(
            new CustomEvent("edit-configuration", {
              bubbles: true,
            })
          );
        }
        break;
      default:
        break;
    }
  }

  /**
   * Select the NSFOCUS or QQ setup flow.
   *
   * @param {"nsfocus"|"qq"} flow - The selected setup flow.
   */
  #selectSetupFlow(flow) {
    this.#selectedFlow = flow;
    this.#emailInputControl.hidden = true;
    this.#emailSplitInputControl.hidden = false;

    for (const button of this.#setupButtons) {
      button.setAttribute(
        "aria-pressed",
        String(button.dataset.setupType == flow)
      );
    }

    this.#populateDomainOptions(flow);

    const { local, domain } = this.#getEmailParts();
    const options = SETUP_FLOWS[flow];
    const selected = options.find(option => option.domain === domain) || options[0];
    this.#emailDomainSelect.value = selected.domain;
    this.#emailLocalPart.value = local;
    this.#updateSetupTypeFromDomain();
    this.#syncSplitEmail();
    this.#emailLocalPart.focus();
  }

  /**
   * Populate the domain selector with the options for the selected flow.
   *
   * @param {"nsfocus"|"qq"} flow - The selected setup flow.
   */
  #populateDomainOptions(flow) {
    const options = SETUP_FLOWS[flow].map(({ domain }) => {
      const option = document.createElement("option");
      option.value = domain;
      option.textContent = `@${domain}`;
      return option;
    });
    this.#emailDomainSelect.replaceChildren(...options);
  }

  /**
   * Derive the effective setup type from the selected flow and domain.
   */
  #updateSetupTypeFromDomain() {
    const option = SETUP_FLOWS[this.#selectedFlow]?.find(
      item => item.domain === this.#emailDomainSelect.value
    );
    this.#setupType = option?.setupType || null;
    this.setAttribute(
      "data-mail-setup-type",
      this.#setupType || this.#selectedFlow
    );
  }

  /**
   * Split the full email address into local part and domain.
   *
   * @returns {{local: string, domain: string}} The email parts.
   */
  #getEmailParts() {
    const value = this.#email.value;
    const at = value.indexOf("@");
    if (at < 0) {
      return { local: value, domain: "" };
    }
    return { local: value.slice(0, at), domain: value.slice(at + 1) };
  }

  /**
   * Synchronize the hidden full email input with the split inputs.
   */
  #syncSplitEmail() {
    const local = this.#emailLocalPart.value;
    this.#email.value = local ? `${local}@${this.#emailDomainSelect.value}` : "";
    this.checkValidEmailForm({ showErrors: false });
  }

  /**
   * Resets currentConfig, and resets and re-validates the form.
   */
  resetState() {
    this.querySelector("#autoConfigEmailForm").reset();
    this.#currentConfig = {};
    this.#touchedInputs = new WeakSet();
    this.#selectedFlow = null;
    this.#setupType = null;
    this.removeAttribute("data-mail-setup-type");
    this.#emailInputControl.hidden = false;
    this.#emailSplitInputControl.hidden = true;
    this.#emailLocalPart.value = "";
    this.#emailDomainSelect.replaceChildren();
    for (const button of this.#setupButtons) {
      button.setAttribute("aria-pressed", "false");
    }

    if ("@mozilla.org/userinfo;1" in Cc) {
      const userInfo = Cc["@mozilla.org/userinfo;1"].getService(Ci.nsIUserInfo);
      this.#realName.value = userInfo.fullname;
    }
    this.checkValidEmailForm({ showErrors: false });
  }

  /**
   * This sets the focus, and the focus needs to be applied to the correct
   * field when this view is either loaded or is revisited by going back.
   */
  setState() {
    if (!this.#selectedFlow) {
      this.#setupButtons[0]?.focus();
      return;
    }

    const focusedInput = this.#emailLocalPart.value
      ? this.#emailDomainSelect
      : this.#emailLocalPart;
    focusedInput.focus();
  }

  /**
   * Check whether the user entered the minimum amount of information needed to
   * update the hostname and domain for the complete form.
   *
   * @param {object} [options]
   * @param {boolean} [options.showErrors=true] - Whether invalid fields should
   *   be exposed visually.
   */
  checkValidEmailForm({ showErrors = true } = {}) {
    const nameValidity = this.#realName.checkValidity();
    const emailValidity = this.#email.checkValidity();

    this.#realName.setAttribute(
      "aria-invalid",
      !nameValidity && (showErrors || this.#touchedInputs.has(this.#realName))
    );
    this.#email.setAttribute(
      "aria-invalid",
      !emailValidity && (showErrors || this.#touchedInputs.has(this.#email))
    );
    const completed = !!this.#setupType && nameValidity && emailValidity;

    // TODO: Check for domain extension when validating email address.

    this.#currentConfig = {
      realName: this.#realName.value,
      email: this.#email.value,
      setupType: this.#setupType,
    };

    this.#manualConfigButton.classList.toggle("visibility-hidden", !completed);
    this.dispatchEvent(
      new CustomEvent("config-updated", {
        bubbles: true,
        detail: { completed },
      })
    );
  }

  /**
   * Return the current state of the email setup form.
   */
  captureState() {
    return this.#currentConfig;
  }

  set disabled(val) {
    for (const input of this.querySelectorAll("input")) {
      input.disabled = val;
    }
    this.#manualConfigButton.disabled = val;
    this.#emailDomainSelect.disabled = val;
    for (const button of this.#setupButtons) {
      button.disabled = val;
    }
  }
}

customElements.define("email-auto-form", EmailAutoForm);
