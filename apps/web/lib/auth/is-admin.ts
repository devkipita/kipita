import type { SupabaseClient } from "@supabase/supabase-js";

/**
 * Whether the signed-in user is an admin. The `users.is_admin` column is not readable through the API
 * (migration 096), so every admin check asks the database through `is_admin()`.
 */
export async function currentUserIsAdmin(supabase: SupabaseClient): Promise<boolean> {
  const { data, error } = await supabase.rpc("is_admin");
  return !error && data === true;
}
