# React + Vite

## Wash database setup

- **Existing project, keep the data.** Apply only the migrations you still need from `supabase/migrations`.
- **Existing project, start over.** Run `supabase/sql/wash_reset_and_rebuild.sql` in the Wash project’s SQL Editor. The script deletes Wash application data and installs the latest schema in the same transaction. It keeps login accounts and restores admin access by default. Set the `wash_reset_options` value to `true` only if you also want to delete every Auth account in that Supabase project.
- **Fresh project.** Run `supabase/sql/wash_latest_schema.sql` once in the SQL Editor. To create your first admin, create the login account and run the commented admin update at the bottom of the file with that account’s exact email.

The two setup scripts are alternatives. Both install the schema with prepaid checkout off.

## Wash job approval and attachments

If **All jobs** reports a missing `moderation_status` column or a database update, open the Wash project’s **SQL Editor** and run the entire `supabase/migrations/20261127000600_review_jobs_and_store_media.sql` file. Apply the wallet migration (`20261127000400_add_prepaid_booking_wallets.sql`) first if the project still needs it. The job review migration can be rerun and preserves existing data. The latest setup scripts already include it.

If **Delete job** reports that it needs a database migration, run the entire `supabase/migrations/20261127000500_admin_delete_available_jobs.sql` file in the same project’s **SQL Editor**. This repair is safe to rerun and can be applied after the job review migration. It installs the delete function and reloads the Supabase API schema without altering any jobs.

New requests and existing unclaimed requests go to **All jobs → Pending review**. Admins can open a request, review its photos and videos, and approve it for the cleaner job board. Approved cleaners can open those attachments before accepting and view the private address after acceptance.

Photos and videos are stored in the private `wash-job-media` bucket. Previews selected in older versions were local to the browser. If you use the reset script later, empty this bucket through the Supabase Storage dashboard before running the reset.

## Wash prepaid bookings and wallet

To add wallets to an existing project that has the earlier Wash schema, run `supabase/migrations/20261127000400_add_prepaid_booking_wallets.sql` once in the Supabase SQL Editor. The wallet migration installs with prepaid checkout turned off. Earlier requests have no payment history. Unfunded requests leave the cleaner job board after prepaid checkout is enabled.

### Database flow

| Step | Supabase function | Result |
| --- | --- | --- |
| Customer submits a request | `create_cleaning_request` | In prepaid mode, creates a request awaiting payment and a price snapshot in `booking_finances`. |
| Payment provider confirms payment | `confirm_cleaning_payment` | A trusted server verifies the provider’s payment, then records the funds held for the booking and opens the job. The same provider payment can only fund one request. |
| Approved cleaner accepts | `accept_cleaning_job` | Assigns the funded job to one cleaner account. |
| Assigned cleaner completes the work | `mark_cleaning_complete` | Moves the booking to customer approval. |
| Customer approves and rates the work | `approve_cleaning_work` | Saves the review and settles the held amount in one transaction. |
| Customer cancels before acceptance | `cancel_prepaid_cleaning_request` | Cancels the request. A confirmed payment becomes a full customer wallet credit, including if its confirmation arrives after cancellation. |
| Admin removes an available job | `delete_available_cleaning_job` | Deletes a job that has no payment record. A prepaid job is cancelled and credited to the customer’s wallet. |
| User checks their wallet | `get_my_wash_wallet` | Returns held payments, customer credits, and cleaner earnings in MYR sen. |

The checkout fee is 3% of the cleaning price and is added to the amount the customer pays. Ratings of 1 or 2 out of 5 move 50% of the cleaning price to the customer’s wallet. Ratings of 3–5 release the full cleaning price to the assigned cleaner. For a RM100 cleaning price and a 2-star rating, Wash records RM103 paid, RM50 in cleaner earnings, RM50 in customer credit, and RM3 in fees. One cleaner account handles the booking and receives the earnings when the request specifies multiple cleaners.

### Turning on prepaid checkout

Implement the checkout and approval screens and connect your payment provider before enabling prepayment. Call `confirm_cleaning_payment` only from a server or Supabase Edge Function with the service-role credentials, after verifying a successful provider payment for the exact request, amount and currency. Keep those credentials on the server. The ledger records amounts held and owed. Charging cards, spending wallet credits, refunds to payment methods, and bank payouts each need their own integration.

Once the integration is ready, activate prepaid checkout in the Supabase SQL Editor.

```sql
update private.wash_checkout_settings
set require_prepayment = true
where singleton;
```

This template provides a minimal setup to get React working in Vite with HMR and some ESLint rules.

Currently, two official plugins are available:

- [@vitejs/plugin-react](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react) uses [Oxc](https://oxc.rs)
- [@vitejs/plugin-react-swc](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react-swc) uses [SWC](https://swc.rs/)

## React Compiler

The React Compiler is not enabled on this template because of its impact on dev & build performances. To add it, see [this documentation](https://react.dev/learn/react-compiler/installation).

## Expanding the ESLint configuration

If you are developing a production application, we recommend using TypeScript with type-aware lint rules enabled. Check out the [TS template](https://github.com/vitejs/vite/tree/main/packages/create-vite/template-react-ts) for information on how to integrate TypeScript and [`typescript-eslint`](https://typescript-eslint.io) in your project.
