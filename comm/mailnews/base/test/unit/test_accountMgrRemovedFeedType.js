/* Any copyright is dedicated to the Public Domain.
 * http://creativecommons.org/publicdomain/zero/1.0/ */

/**
 * Tests that accounts of the removed Feed server type are kept in prefs but
 * hidden from the account list, and do not prevent account reordering.
 */
function run_test() {
  Services.prefs.setCharPref("mail.account.account1.identities", "");
  Services.prefs.setCharPref("mail.account.account1.server", "server1");
  Services.prefs.setCharPref("mail.server.server1.type", "rss");
  Services.prefs.setCharPref("mail.server.server1.hostname", "Feeds");
  Services.prefs.setCharPref("mail.server.server1.userName", "nobody");
  Services.prefs.setCharPref("mail.server.server1.name", "Blogs & News Feeds");

  Services.prefs.setCharPref("mail.account.account2.identities", "");
  Services.prefs.setCharPref("mail.account.account2.server", "server2");
  Services.prefs.setCharPref("mail.server.server2.type", "none");
  Services.prefs.setCharPref("mail.server.server2.hostname", "Local Folders");
  Services.prefs.setCharPref("mail.server.server2.userName", "nobody");
  Services.prefs.setCharPref(
    "mail.server.server2.directory-rel",
    "[ProfD]Mail/Local Folders"
  );

  Services.prefs.setCharPref(
    "mail.accountmanager.accounts",
    "account1,account2"
  );
  Services.prefs.setCharPref("mail.accountmanager.defaultaccount", "account1");

  Assert.equal(
    MailServices.accounts.accounts.length,
    1,
    "The removed Feed account should not be listed"
  );
  Assert.equal(
    MailServices.accounts.accounts[0].key,
    "account2",
    "The Local Folders account should still be listed"
  );
  Assert.equal(
    Services.prefs.getCharPref("mail.accountmanager.accounts"),
    "account1,account2",
    "The removed Feed account should be kept in prefs"
  );
  Assert.equal(
    MailServices.accounts.defaultAccount,
    null,
    "The removed Feed account should not become the default account"
  );

  MailServices.accounts.reorderAccounts(["account2"]);
  Assert.equal(
    Services.prefs.getCharPref("mail.accountmanager.accounts"),
    "account2,account1",
    "Reordering the visible accounts should keep the removed Feed account"
  );
}
