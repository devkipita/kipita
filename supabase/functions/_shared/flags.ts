import type { SupabaseClient } from 'https://esm.sh/@supabase/supabase-js@2.49.1';

export async function flagEnabled(supabase: SupabaseClient, key: string): Promise<boolean> {
  const { data, error } = await supabase.rpc('flag_enabled', { p_key: key });
  return !error && data === true;
}
