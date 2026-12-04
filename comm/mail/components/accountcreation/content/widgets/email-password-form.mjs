/* This Source Code Form is subject to the terms of the Mozilla Public
 * License, v. 2.0. If a copy of the MPL was not distributed with this
 * file, You can obtain one at http://mozilla.org/MPL/2.0/. */

import { getLazyTemplate } from "moz-src:///comm/mail/base/content/modules/TemplateLoader.mjs";
import templateMarkup from "../../templates/email-password-form.html" with { type: "text" };
import { AccountHubStep } from "./account-hub-step.mjs";

const { XPCOMUtils } = ChromeUtils.importESModule(
  "resource://gre/modules/XPCOMUtils.sys.mjs"
);

const AUTHORIZATION_CODE_TYPES = new Set([
  "netease",
  "cmcc139",
  "ctc189",
  "unicomWo",
  "sina",
  "sohu",
]);

/**
 * @typedef {object} UsernamePassword
 * @property {string} password - Password used with an existing username to
 *  login.
 * @property {string} outgoingPassword - Optional separate password for the
 *  outgoing server.
 * @property {boolean} rememberPassword - Remember the password when fetching
 *  account information.
 */

/**
 * Account Hub Email Password Form Template
 */
export class EmailPasswordForm extends AccountHubStep {
  /**
   * The form template. Subclasses can supply their own template.
   *
   * @type {DocumentFragment}
   */
  static template;
  static {
    getLazyTemplate(this, templateMarkup);
  }

  constructor() {
    super();
    XPCOMUtils.defineLazyPreferenceGetter(
      this,
      "rememberSignons",
      "signon.rememberSignons",
      true,
      (prefName, oldValue, newValue) => this.#setRememberPasswordInput(newValue)
    );
  }

  /**
   * The password input field
   *
   * @type {HTMLInputElement}
   */
  #password;

  /**
   * The outgoing password input field.
   *
   * @type {HTMLInputElement}
   */
  #outgoingPassword;

  /**
   * The container for the outgoing password input.
   *
   * @type {HTMLElement}
   */
  #outgoingPasswordContainer;

  /**
   * The QQ authorization code instructions block.
   *
   * @type {HTMLElement}
   */
  #qqPasswordHelp;

  /**
   * The iCloud app-specific password instructions block.
   *
   * @type {HTMLElement}
   */
  #icloudPasswordHelp;

  /**
   * The client authorization code instructions block.
   *
   * @type {HTMLElement}
   */
  #codePasswordHelp;

  /**
   * The main password field label.
   *
   * @type {HTMLLabelElement}
   */
  #passwordLabel;

  /**
   * The remember password checkbox label.
   *
   * @type {HTMLElement}
   */
  #rememberPasswordLabel;

  /**
   * The selector to get the form element.
   *
   * @type {string}
   * @protected
   */
  _formSelector = "#passwordForm";
  /**
   * The selector to get the password input.
   *
   * @type {string}
   * @protected
   */
  _passwordSelector = "#password";
  /**
   * The selector to get the remember password checkbox.
   *
   * @type {string}
   * @protected
   */
  _rememberPasswordSelector = "#rememberPassword";

  /**
   * The remember checkbox.
   *
   * @type {HTMLInputElement}
   */
  #rememberPassword;

  connectedCallback() {
    if (this.hasConnected) {
      return;
    }
    this.hasConnected = true;

    super.connectedCallback();

    const template = this.ownerDocument.importNode(
      this.constructor.template,
      true
    );
    this.appendChild(template);
    this.ready = this.l10n.translateFragment(this);

    this.#password = this.querySelector(this._passwordSelector);
    this.#rememberPassword = this.querySelector(this._rememberPasswordSelector);
    this.#outgoingPassword = this.querySelector("#outgoingPassword");
    this.#outgoingPasswordContainer = this.querySelector(
      "#outgoingPasswordContainer"
    );
    this.#qqPasswordHelp = this.querySelector("#qqPasswordHelp");
    this.#icloudPasswordHelp = this.querySelector("#icloudPasswordHelp");
    this.#codePasswordHelp = this.querySelector("#codePasswordHelp");
    this.#passwordLabel = this.querySelector(
      `label[for="${this.#password.id}"]`
    );
    this.#rememberPasswordLabel = this.querySelector(".checkbox-label");
    // Email and Address Book forms can coexist in the same shadow root.
    this.#password.id = `${this.localName}-${crypto.randomUUID()}`;
    this.#passwordLabel.htmlFor = this.#password.id;

    const outgoingPasswordLabel = this.querySelector(
      `label[for="${this.#outgoingPassword.id}"]`
    );
    this.#outgoingPassword.id = `${this.localName}-${crypto.randomUUID()}`;
    outgoingPasswordLabel.htmlFor = this.#outgoingPassword.id;

    this.#password.focus();

    // Disable the remember password checkbox if the pref is false.
    this.#setRememberPasswordInput(this.rememberSignons);

    this.#password.addEventListener("input", this);
    this.#outgoingPassword.addEventListener("input", this);
  }

  handleEvent(event) {
    switch (event.type) {
      case "input":
        this.dispatchEvent(
          new CustomEvent("config-updated", {
            bubbles: true,
            detail: { completed: this.#isFormComplete() },
          })
        );
        break;
      default:
        break;
    }
  }

  /**
   * Check whether all required password fields are filled.
   *
   * @returns {boolean} Whether the form is complete.
   */
  #isFormComplete() {
    return (
      this.#password.checkValidity() && this.#outgoingPassword.checkValidity()
    );
  }

  /**
   * Show or hide the setup-specific password instructions.
   *
   * @param {?string} type - The setup type whose instructions to show, or null
   *   to hide all instructions.
   */
  setPasswordHelp(type) {
    const showQQ = type === "qq";
    const showICloud = type === "icloud";
    const showCode = AUTHORIZATION_CODE_TYPES.has(type);
    this.#qqPasswordHelp.hidden = !showQQ;
    this.#icloudPasswordHelp.hidden = !showICloud;
    this.#codePasswordHelp.hidden = !showCode;
    this.querySelector(".password-form-body")?.classList.toggle(
      "password-help-visible",
      showQQ || showICloud || showCode
    );
  }

  /**
   * Show or hide the optional outgoing password field.
   *
   * @param {boolean} show - Whether to show the outgoing password field.
   */
  setShowOutgoingPassword(show) {
    this.#outgoingPasswordContainer.hidden = !show;
    // The incoming password is optional for external accounts, while the
    // outgoing password is required to send mail.
    this.#password.required = !show;
    this.#outgoingPassword.required = show;
    if (!show) {
      this.#outgoingPassword.value = "";
    }
    document.l10n.setAttributes(
      this.#passwordLabel,
      show
        ? "account-hub-incoming-password-label"
        : "account-hub-password-label"
    );
    document.l10n.setAttributes(
      this.#rememberPasswordLabel,
      show
        ? "account-hub-remember-outgoing-password"
        : "account-hub-remember-password"
    );
    this.dispatchEvent(
      new CustomEvent("config-updated", {
        bubbles: true,
        detail: { completed: this.#isFormComplete() },
      })
    );
  }

  /**
   * Resets the password field.
   */
  setState() {
    this.querySelector(this._formSelector).reset();
    this.#password.focus();
  }

  /**
   * Return the current state of the email setup form.
   *
   * @returns {UsernamePassword}
   */
  captureState() {
    return {
      password: this.#password.value,
      outgoingPassword: this.#outgoingPassword.value,
      rememberPassword: this.#rememberPassword.checked,
    };
  }

  /**
   * Updates the remember password input checkbox depending on the user's
   * preference for allowing remembering a password.
   *
   * @param {boolean} allowed - If form is allowed to remember password.
   */
  #setRememberPasswordInput(allowed) {
    this.#rememberPassword.defaultChecked = allowed;
    this.#rememberPassword.checked = allowed;
    this.#rememberPassword.disabled = !allowed;
  }
}

customElements.define("email-password-form", EmailPasswordForm);
