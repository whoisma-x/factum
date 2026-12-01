# Account deletion and Apple sign-in

Enable Sign in with Apple for the com.macos.factum App ID in Apple Developer and refresh the app's provisioning profile. Enable the Apple provider in Supabase Authentication and allow the native bundle identifier com.macos.factum.

Apply the account deletion migration to a staging copy of the app database first. The repository contains the league schema and Swift models but lacks the production DDL for the original social tables. Check the deployed foreign keys, user-generated content tables and Storage buckets. Verify that deleting a disposable account removes its uploads, profile, social records and authentication identity while retaining another user's data.

Set the Edge Function secret APPLE_CLIENT_SECRET to an Apple-signed client secret JWT issued for com.macos.factum. Rotate it before expiration. Supabase supplies SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY to hosted functions. Keep the service key and Apple signing credentials on the server.

From the repository root, link the Supabase CLI to the intended project, apply the migration, and deploy the function. The function authenticates the submitted access token with Supabase Auth before using administrative privileges.

    supabase link --project-ref <project-ref>
    supabase db push
    supabase functions deploy delete-account --no-verify-jwt

Verify Apple login with Hide My Email and deletion using disposable Apple and email accounts. Also verify that an unauthenticated request cannot delete anything. Repeat the deployment in production after staging verification.

For App Review, record a disposable account on a physical iPhone or iPad. Show sign-in, Profile, Settings, Delete Account, the destructive confirmation, and the deletion success message. Add the recording to App Review Information before submitting the signed build.
