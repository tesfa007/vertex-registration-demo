# Vertex-CBS project structure

| Folder or file | What it is |
|---|---|
| `mobile-app/` | Customer app. Complete on its own: page, styles, scripts and pictures. It can be uploaded to a separate address such as `app.<domain>`. |
| `staff-portal/` | Staff portal page, styles and scripts. |
| `modules/core-backend/js/` | Sign-in, permissions and money figures of the staff portal. |
| `modules/assistant/`, `vertex-assistant.html` | Old system guide. Kept here, not published. |
| `assets/` | Pictures of the staff portal and the start page. |
| `index.html` | Start page with links to both. |
| `mobile-setup/customer-registration.html` | Only forwards old links to `mobile-app/`. |
| `supabase/migrations/` | Database changes, applied in order. Never edit one that was applied. |
| `supabase/functions/` | Server functions, deployed separately. |

The customer app and the staff portal use the **same database**, so a deposit entered by staff is seen by the customer. Database rules decide what each person can see.
The database address is set in two files: `mobile-app/js/customer-client.js` and `modules/core-backend/js/supabase-client.js`.
Email links return to the app's own address, which must be allowed in Supabase under Authentication > URL Configuration.
