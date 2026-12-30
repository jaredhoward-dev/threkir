# Pro free trial: store and RevenueCat setup

What a 14-day free trial of Pro needs on the App Store, on Google Play and in RevenueCat, the owner's console steps, how to check it without a real charge, and what the app must say before a trial starts. Written for issue #1753. Every external fact below names its source in [Sources](#sources), each checked on 2026-12-30. Where a source did not answer, this page says so instead of filling the gap.

The app side is already built: the mobile Pro screen states a store introductory offer on the plan it applies to and only to a buyer who will get it ([paywall.md § Regional availability & international payments](../features/paywall.md#regional-availability--international-payments), [decisions § 2615](../architecture/decisions.md)). A trial is a store offer, so turning it on is console work.

## Summary

| Store | What is needed | Who | App release needed? |
|---|---|---|---|
| App Store | A **Free** introductory offer of **2 Weeks** on `pro_monthly` and on `pro_annual` (subscription group `Threkir Pro`), all countries and regions | Owner, App Store Connect | No. The offer reaches the installed app through StoreKit. Apple's help page does not say so in words (S1); the app reads it from the product, and [verification](#verify-without-a-real-charge) confirms it |
| Google Play | An **offer** with one **Free trial** phase of 2 weeks on base plan `monthly` of `pro_monthly` and on base plan `annual` of `pro_annual`, eligibility **New customer acquisition** | Owner, Play Console | No. RevenueCat says Play Console edits "will be available in your app within a few hours" (S9) |
| RevenueCat | Nothing to change for a store-side trial: products stay mapped as they are, and the SDK reads the offer from the store | Nobody | No |
| Web (RevenueCat Web Billing) | Out of scope here (issue #1081). See [Web, for later](#web-for-later) | Later | Web release |
| App | Offering the trial when a runner creates a race plan, with the disclosures in [What the app must say](#what-the-app-must-say-before-a-trial-starts) | Issue #1753 code | Yes, for the new offer surface only. The Pro screen shows the trial with no release |

## What is configured today

From the repo and the payments walkthrough (issue #1081), not from the consoles:

- **App Store Connect:** subscription group `Threkir Pro` holds `pro_monthly` (1 month, $9.99) and `pro_annual` (1 year, $79.99). An In-App Purchase key and an App Store Connect API key are uploaded to RevenueCat, and App Store Server Notifications V2 point at RevenueCat.
- **Play Console:** subscription `pro_monthly` with base plan `monthly` ($9.99) and subscription `pro_annual` with base plan `annual` ($79.99), both auto-renewing and active, recorded on 2026-10-14 as having **no offers**. Real-time developer notifications reach RevenueCat. A licence-tester list exists.
- **RevenueCat:** offering `default`, packages `$rc_monthly` and `$rc_annual`, entitlement `threkir_pro`. The Play products are imported as `pro_monthly:monthly` and `pro_annual:annual`.
- **App:** `proIntroOffer` and `introEligiblePlans` in `apps/mobile_android/lib/revenuecat.dart` (iOS twin identical) read the offer; PR #1483 recorded "No offer exists in either console yet".

**What the repo cannot tell you.** The live console state is the owner's to read. Whether an offer has been added since those dates, which countries each product is sold in, and the exact labels a console shows today can only be confirmed on screen. If a label below differs from what you see, trust the screen.

## What each store offers

### App Store

- **14 days is available, worded as 2 weeks.** The free-trial durations are "3 Days. 1 or 2 Weeks. 1, 2, 3, or 6 Months. 1 Year." (S1). There is no "14 days" choice.
- **Three offer types:** "free trial, pay up front, and pay as you go" (S1). A trial is **Free**.
- **One offer per person per subscription group.** "each person is only eligible to redeem one introductory offer per subscription group", and "New and returning customers are only eligible to use one introductory offer per subscription group. For example, if a customer uses a free trial and then upgrades to a subscription product in the same group that also has a free trial, they aren't eligible for the second offer." (S1). Both Pro products are in one group, so a runner gets one trial across monthly and yearly.
- **Per storefront, with dates.** "You can have one current and one future introductory offer per storefront." An offer cannot be edited: "delete it and create a new one" (S1).
- **Applied by Apple.** RevenueCat: introductory offers are "Applied by Apple to eligible purchases automatically" (S7).
- **What StoreKit returns:** not confirmed from Apple. Apple's StoreKit page on introductory offers could not be retrieved on the check date, so whether a 2-week trial arrives as "2 weeks" or "14 days" is unverified. The app handles both (it prints the unit and count the store gives). See step 6 of the App Store verification.

### Google Play

- **Any length from 3 days to 3 years.** "Free trials must be between 3 days and 3 years", entered as "the number of days, weeks, or months" (S4).
- **Offers sit on a base plan.** Only auto-renewing base plans can have offers; an offer is Draft, Inactive or Active (S5).
- **Eligibility is one of three:** "New customer acquisition", "Upgrade" or "Developer determined". New customer acquisition is then either "Never had this subscription" or "Never had any subscription" (S4).
- **Play decides eligibility and hides what a buyer cannot have.** An offer the buyer is not eligible for "will not show up in the `subscriptionOptions` of the `StoreProduct` in the SDK at all" (S8). A buyer who is not eligible can still buy the base plan at full price (S5).
- **Tags** are optional labels the buyer never sees (S5). RevenueCat reads two: `rc-ignore-offer` and `rc-customer-center` take an offer out of automatic selection (S8, S10). The trial offer must carry neither.
- **How the offer is chosen.** RevenueCat's SDK buys through a default option: "Find the longest free trial the customer is eligible for"; "If there is no free trial, find the cheapest introductory period the customer is eligible for"; "If there is none, fall back to the base plan" (S7; the same rule in the SDK source, S10). With one trial offer per base plan, an eligible buyer gets the trial and everyone else gets the base plan.
- **Regions.** "Your offer automatically inherits the availability of the base plan it's associated with." (S4)

### RevenueCat

- **No dashboard change for a store-side trial.** RevenueCat products map to the App Store product and to the Play base plan (S9); the offer is read from the store by the SDK at run time (S7, S8). No RevenueCat page read for this write-up asks for a re-import or a setting after an offer is added. That is an absence of a requirement, not a stated guarantee, so the verification steps below are the proof.
- **Eligibility check is iOS only.** "Checking introductory eligibility is only supported on iOS", it is "a best-effort approach", and "The native store payment sheet will ultimately display the correct eligibility before the customer subscribes." (S7). On Android the cross-platform check "will not return a valid eligibility". This is exactly how the app is built (decisions § 2615): iOS asks and shows the trial only on an explicit Eligible; Android treats the offer's presence as the answer.
- **A trial grants Pro.** The webhook (`apps/backend/supabase/functions/revenuecat-webhook/`) treats `INITIAL_PURCHASE` as activating and does not read the period type, so a runner in a trial is `pro` and passes the server's Pro check like a paying subscriber. A trial cancelled before it ends keeps Pro until the trial's end, then `EXPIRATION` returns the tier to free.

## Owner steps

Do the App Store first: its offer cannot be edited afterwards, so read the review screen before confirming. Neither store charges anything for creating an offer.

### App Store Connect

Repeat steps 4 to 10 for `pro_monthly`, then for `pro_annual`. Labels are Apple's own (S1).

1. Open App Store Connect. From **Apps**, select **Threkir**.
2. In the sidebar, click **Subscriptions**.
3. Choose the subscription group **Threkir Pro**.
4. Select the subscription (`pro_monthly` first). Go to the **Subscription Prices** section and click **View all Subscription pricing**.
5. Select **Set up Introductory Offer**.
6. Countries or regions: select **all** of them, then click **Next**. A runner in a country left out sees no trial.
7. Start date: **today**. End date: the latest the screen allows, or no end date if the screen offers that (Apple's page does not say whether it does). Click **Next**.
8. Type: **Free**. Duration: **2 Weeks**.
9. If the screen then lists per-storefront prices, leave them as they are and click **Next**.
10. Read the summary: Free, 2 Weeks, all countries, start today. Click **Confirm**.

Your Apple account needs the Account Holder, Admin, App Manager or Marketing role (S1).

### Play Console

Repeat steps 2 to 11 for `pro_monthly` (base plan `monthly`), then for `pro_annual` (base plan `annual`). Labels are Google's own (S4).

1. Open Play Console, select **Threkir**, then go to **Monetize with Play > Products > Subscriptions**.
2. Next to `pro_monthly`, click the right arrow to open the subscription details.
3. In the **Base plans and offers** section, click **Add offer**.
4. Select the base plan `monthly` from the drop-down list and click **Add offer**.
5. Offer ID: `trial-2w`. (Use the same ID on `pro_annual`; an offer ID only has to be unique within its base plan.)
6. Availability: leave as inherited from the base plan. Do not open **Manage country/region availability**.
7. Eligibility criteria: **New customer acquisition**, then **Never had any subscription**. This is the choice that gives one trial per runner across monthly and yearly, as the App Store does. "Never had this subscription" would let a runner take a trial on monthly and a second on yearly.
8. Tags: leave empty.
9. Under **Phases**, click **Add phase**. Type: **Free trial**. Duration: **2**, unit **weeks**. Add no second phase.
10. Click **Save**.
11. Click **Activate**.

Enter the length as 2 weeks, not 14 days, if the unit list offers weeks: the Pro screen prints the unit the store gives, and the App Store only has "2 Weeks", so the same unit keeps the wording the same on both phones. If Play shows only days, enter 14.

### RevenueCat

Nothing to set. Do not re-import products and do not create new ones.

## Verify without a real charge

Apple's product changes can take "up to 1 hour" to reach the sandbox (S1); Play's take "a few hours" (S9). Wait before concluding an offer is missing.

### App Store (sandbox tester)

1. On a test iPhone with a TestFlight or development build, sign in with the sandbox tester account, as in [local_testing_stubs.md](../testing/local_testing_stubs.md) (the iOS steps under the store sandbox accounts).
2. Use a sandbox account that has never bought Pro. If yours has, either create a new sandbox tester or clear its history: App Store Connect > **Users and Access** > **Sandbox** > select the tester > **Clear Purchase History** (S3). Apple's page does not say whether clearing history also restores trial eligibility, so a new tester is the sure route.
3. Open the Pro screen in the app's settings. Expect each plan's tile to state the trial with the price it renews at, in the form "2 weeks free, then $79.99/year" and "2 weeks free, then $9.99/month".
4. Start creating a plan for a race. Expect the new trial offer there to show the same length and the same renewal price as the Pro screen.
5. Tap to start the trial. Apple's payment sheet must show the free period and the price after it. Confirm with the sandbox password. Nothing is charged in the sandbox.
6. Note the wording on the tile: "2 weeks" or "14 days". Either is correct; record which, because Apple's StoreKit reference could not be read for this page.
7. Pro unlocks at once. Sandbox time is compressed (by default "1 month = 5 minutes", a year is 1 hour, and a subscription renews up to 12 times, S3). Apple's page lists renewal speeds per subscription length and does not give a separate figure for a trial.
8. Sign in with a sandbox account that has already used the trial. Expect the Pro screen and the race-plan offer to show the full price with no mention of a trial.

### Google Play (licence tester)

1. Use a Google account on the licence-tester list, on a phone with a build from the Internal track.
2. Open the Pro screen in the app's settings. Expect "2 weeks free, then $79.99/year" and "2 weeks free, then $9.99/month" (or "14 days free" if the length was entered in days).
3. Start creating a plan for a race and expect the same trial there.
4. Start the trial and pay with **Test card, always approves**. Licence testers "use mock test payment cards ... without real charges" (S6).
5. A test free trial lasts **3 minutes**, then the subscription renews every 5 minutes (monthly) or 30 minutes (yearly), at most six times (S6).
6. Open the Pro screen again with the same account after it lapses. Expect the full price with no trial, because the account has now had a subscription.
7. To test the trial again on the same account, install **Play Billing Lab**, tick **Test free trial or introductory offer**, and apply it before starting the purchase (S6).

### RevenueCat

In the RevenueCat dashboard, find the test customer among the sandbox data and expect an active `threkir_pro` entitlement. In the app, the Pro screen shows the runner as Pro. How the dashboard labels a trial purchase was not checked against a RevenueCat page.

## What the app must say before a trial starts

Lanes that build the race-plan offer and the Pro screen are checked against this list. Each item names who requires it. All of it must be visible without an extra tap: Play's policy says "Users should not have to perform any additional action to review the information." (S5b)

| # | The screen must show | Required by |
|---|---|---|
| 1 | How long the trial lasts, from the store's offer, not a hard-coded "14 days" | Apple: "clearly indicate how long the free trial lasts" (S2); Play: "the duration" (S5b) |
| 2 | The price charged when the trial ends, in the store's localised price string, and the billing period (per month or per year) | Apple: "the price billed once the free trial is over" and "Full renewal price, shown clearly and prominently, and localized" (S2); Play: "how much the paid subscription will cost", "the frequency of your billing cycle" (S5b) |
| 3 | That it renews by itself until cancelled | Play: "the automatic renewal terms" (S5b) |
| 4 | When the first charge happens (the trial's last day, as a date) | Play: "how and when a free trial will convert to a paid subscription" (S5b); issue #1753 asks for the renewal date |
| 5 | How to cancel, and that cancelling before that date costs nothing | Play: "how a user can cancel if they do not want to convert" and "must clearly disclose how a user can manage or cancel their subscription" (S5b) |
| 6 | What Pro gives (the plan adjusts itself) and the subscription's name | Apple: "Subscription name and duration, and the content or services provided" (S2); Play: "description of accessible content or services" (S5b) |
| 7 | The amount billed is the most prominent price on the screen; a per-month breakdown of the yearly price, if shown, is smaller | Apple: "the amount that will be billed must be the most prominent pricing element" (S2) |
| 8 | A way to restore a purchase | Apple: "A way for current subscribers to sign in or restore purchases" (S2) |
| 9 | Links to the Terms of Use and the Privacy Policy | Apple: "your app and App Store metadata must include links to your Terms of Use and Privacy Policy" (S2) |
| 10 | No trial wording at all for a runner who is not eligible | Apple and RevenueCat (S7): show trial terms only on an explicit Eligible. Use `ProPlanOptions.introOfferFor(plan)`; when it is null, show the full price |

Also required, outside the offer screen: an in-app route to cancel. Play: "You must also include in your app access to an easy-to-use, online method to cancel the subscription." (S5b). The app's Manage subscription link to the store's own page is that route.

App Review Guideline 3.1.2 itself says little about trials: a trial is offered "by providing the relevant information set forth in App Store Connect", and before asking a customer to subscribe "you should clearly describe what the user will get for the price" (S2b). It points to Schedule 2 of the Apple Developer Program License Agreement, which sits behind a developer sign-in and was not read for this page.

## A runner who already used a trial

- **App Store.** Not eligible again, on either plan, because eligibility is per subscription group (S1). StoreKit still returns the offer on the product, so the app asks RevenueCat's eligibility check and shows the full price unless the answer is Eligible. If the check fails or answers Unknown, the app shows the full price and Apple's sheet states the real terms: the screen can understate the deal but never promise a trial the sheet refuses (decisions § 2615).
- **Google Play.** With "Never had any subscription", anyone who has ever held `pro_monthly` or `pro_annual` on that Google account gets no trial, and Play does not return the offer, so the app shows the full price (S8).
- **A runner who paid for Pro before and never had a trial.** Play: not eligible (they have had a subscription). App Store: Apple's help page says "new and returning customers" may use one introductory offer per group, which reads as eligible, but it does not spell out this case. The app follows whatever the eligibility check answers.
- **A new account on the same phone.** Eligibility belongs to the Apple Account or Google account, not to the Threkir account. A second Threkir account on a store account that used the trial gets no second trial.
- **In every case** the race-plan offer must fall back to the plain Pro offer at the full price, with no "free" wording (item 10 above).

## Web, for later

Not part of this change (issue #1081). What RevenueCat's Web Billing page says today (S11):

- A product has a **Free trial** setting: "Check this to enable a free trial period, and choose the duration."
- Trial eligibility is one of "Everyone", "Has never made any purchase", "Didn't have any subscription yet", "Didn't have this subscription yet".
- "All other settings are fixed: identifier, product type, duration, free trial, introductory period". Read literally, the existing web `pro_monthly` and `pro_annual` cannot gain a trial by editing; a trial needs new web products attached to the same entitlement and packages. Confirm on the product's edit screen before planning around it.
- The page does not say whether a card is taken at the start of a web trial or how the trial is worded at checkout.

A store trial and a web trial are counted separately: neither Apple nor Google knows about a trial taken on the web, and the reverse.

## Pointers for counsel

Not legal advice. These are starting points for a lawyer's review of the trial's wording, nothing more.

- **United States, ROSCA (15 U.S.C. section 8403).** For an online sale with a negative option, the seller must give text that "clearly and conspicuously discloses all material terms of the transaction before obtaining the consumer's billing information", obtain "express informed consent before charging", and provide "simple mechanisms for a consumer to stop recurring charges" (S12).
- **United States, FTC Negative Option Rule.** The 2024 "click-to-cancel" amendments are not in force. The Eighth Circuit vacated them in 2025, and on 2026-02-12 the FTC restored the earlier rule text to conform to that decision (S13). On 2026-03-13 the FTC published an advance notice of proposed rulemaking asking whether to amend the rule again (S14). State auto-renewal laws were not researched.
- **European Union, 14-day right of withdrawal.** A consumer buying online "can cancel the contract within 14 days without providing any justification"; for services the period runs "14 days after the day the contract was agreed". Digital content is excepted once the consumer "expressly agreed to lose your right of withdrawal by starting the performance" (S15). The EU page does not address subscriptions or free trials. How the withdrawal period sits beside a 14-day trial that converts to a paid term, and whether the stores' own purchase flow collects the consent the exception needs, are questions for counsel. Apple and Google own refunds for in-app purchases ([paywall.md](../features/paywall.md#regional-availability--international-payments)).
- **Google Play, 2027.** Play's subscription policy adds disclosure rules for ongoing eligibility-based discounts (such as student plans) from 2027-01-27 (S5b). A new-customer free trial is not that kind of discount as the policy describes it.

## Sources

All checked 2026-12-30.

| # | Source | URL |
|---|---|---|
| S1 | Apple, App Store Connect Help: Set up introductory offers for auto-renewable subscriptions | https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-introductory-offers-for-auto-renewable-subscriptions |
| S2 | Apple: Auto-renewable Subscriptions (sign-up screen, billing amount, free trials) | https://developer.apple.com/app-store/subscriptions/ |
| S2b | Apple: App Review Guidelines, 3.1.2 | https://developer.apple.com/app-store/review/guidelines/ |
| S3 | Apple, App Store Connect Help: Manage Sandbox Apple Account settings | https://developer.apple.com/help/app-store-connect/test-in-app-purchases/manage-sandbox-apple-account-settings/ |
| S4 | Google, Play Console Help: Create and manage subscriptions | https://support.google.com/googleplay/android-developer/answer/140504 |
| S5 | Google, Play Console Help: Understanding subscriptions | https://support.google.com/googleplay/android-developer/answer/12154973 |
| S5b | Google, Play Console Help: Subscriptions policy | https://support.google.com/googleplay/android-developer/answer/9900533 |
| S6 | Android Developers: Test your billing integration, and Test subscriptions | https://developer.android.com/google/play/billing/test and https://developer.android.com/google/play/billing/test/subscriptions |
| S7 | RevenueCat: Free trials and promotional offers | https://www.revenuecat.com/docs/subscription-guidance/subscription-offers |
| S8 | RevenueCat: Google Play offers | https://www.revenuecat.com/docs/subscription-guidance/subscription-offers/google-play-offers |
| S9 | RevenueCat: Set up in-app purchases in Google Play Console | https://www.revenuecat.com/docs/getting-started/entitlements/android-products |
| S10 | RevenueCat Android SDK source, `SubscriptionOptions.defaultOffer` | https://github.com/RevenueCat/purchases-android/blob/main/purchases/src/main/kotlin/com/revenuecat/purchases/models/SubscriptionOptions.kt |
| S11 | RevenueCat: Configure RevenueCat Billing products and prices | https://www.revenuecat.com/docs/web/web-billing/product-setup |
| S12 | 15 U.S.C. section 8403 (Cornell Legal Information Institute) | https://www.law.cornell.edu/uscode/text/15/8403 |
| S13 | Federal Register, 2026-02-12: Revision of the Negative Option Rule ... To Conform These Rules to Federal Court Decisions | https://www.federalregister.gov/documents/2026/02/12/2026-02866/revision-of-the-negative-option-rule-withdrawal-of-the-cars-rule-removal-of-the-non-compete-rule-to |
| S14 | Federal Register, 2026-03-13: Rule Concerning the Use of Prenotification Negative Option Plans (advance notice); FTC rule page | https://www.federalregister.gov/documents/2026/03/13/2026-04952/rule-concerning-the-use-of-prenotification-negative-option-plans and https://www.ftc.gov/legal-library/browse/rules/negative-option-rule |
| S15 | European Union, Your Europe: Returns | https://europa.eu/youreurope/citizens/consumers/shopping/returns/index_en.htm |

Not available on the check date, so nothing here rests on them:

- Apple's StoreKit page "Implementing introductory offers in your app" (the body did not load), so what StoreKit returns for a 2-week trial is unverified.
- Apple's "Testing an auto-renewable subscription in the sandbox" (not found at the address tried), so the sandbox length of a 2-week trial is unverified.
- Schedule 2 of the Apple Developer Program License Agreement (behind a sign-in).
- How RevenueCat's Flutter plugin turns Play's free-trial phase into the `introductoryPrice` the app reads was not traced to a source. The app's own tests cover the parsing; the licence-tester check above is what proves the Play path end to end.
- S13 was read through a search result's summary of the Federal Register notice and S14's dates through the FTC's rule page, not the full notices.
