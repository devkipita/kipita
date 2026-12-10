import type { SupabaseClient } from "@supabase/supabase-js";

/**
 * A ride's number plate is no longer a column anyone can read from `vehicles` (migration 096). The
 * database hands it only to the ride's driver, an admin, and a passenger whose seat is paid, through
 * `trip_vehicle_plates()`. Pages that show a plate ask for it here, by ride id.
 *
 * Any failure answers "no plate": a screen without a plate is right, a screen that fails is not.
 */
export async function fetchTripPlates(
  supabase: SupabaseClient,
  tripIds: readonly string[],
): Promise<Map<string, string>> {
  const ids = [...new Set(tripIds.filter(Boolean))].slice(0, 50);
  const plates = new Map<string, string>();
  if (ids.length === 0) return plates;

  const { data, error } = await supabase.rpc("trip_vehicle_plates", { p_trip_ids: ids });
  if (error || !Array.isArray(data)) return plates;

  for (const row of data as { trip_id: string; plate_number: string | null }[]) {
    if (row.plate_number) plates.set(row.trip_id, row.plate_number);
  }
  return plates;
}
