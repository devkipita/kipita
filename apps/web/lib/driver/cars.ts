"use server";

import { revalidatePath } from "next/cache";
import { isCarSeats } from "@kipita/shared";
import { createClient } from "@/lib/supabase/server";
import { PLATE_ERROR, isPlate } from "@/lib/home/plate";
import { fetchMyVehicleRows, findByPlate, type GarageCar } from "@/lib/home/vehicle";

/** `seats` counts the driver's own seat too, the way people say it ("a 7-seater"). */
export type CarInput = { make: string; model: string; plate: string; color: string; seats: number };

const SEATS_ERROR = "Pick how many seats it has.";

export type CarResult = { ok: true; car: GarageCar } | { ok: false; error: string };

async function currentUserId(
  supabase: Awaited<ReturnType<typeof createClient>>,
): Promise<string | null> {
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return null;
  const { data } = await supabase.from("users").select("id").eq("auth_id", user.id).maybeSingle();
  return (data?.id as string | undefined) ?? null;
}

export async function saveCarAction(input: CarInput): Promise<CarResult> {
  const titled = (s: string) => s.trim().replace(/\s+/g, " ").replace(/(^|\s)(\p{Ll})/gu, (_, sp, ch) => sp + ch.toUpperCase());
  const make = titled(input.make).slice(0, 40);
  const model = titled(input.model).slice(0, 40);
  const plate = input.plate.trim().toUpperCase();
  const color = input.color.trim().slice(0, 30);

  if (!make || !model) return { ok: false, error: "Add the make and model." };
  if (!isPlate(plate)) return { ok: false, error: PLATE_ERROR };
  if (!isCarSeats(input.seats)) return { ok: false, error: SEATS_ERROR };

  const supabase = await createClient();
  const userId = await currentUserId(supabase);
  if (!userId) return { ok: false, error: "Session expired. Sign in again." };

  const rows = await fetchMyVehicleRows(supabase);
  if (!rows) return { ok: false, error: "Couldn't save that car. Try again." };
  const mine = findByPlate(rows, plate);

  const fields = {
    make,
    model,
    plate_number: plate,
    color: color || "Unspecified",
    seat_capacity: input.seats,
    seats_confirmed_at: new Date().toISOString(),
  };

  const { data, error } = mine
    ? await supabase.from("vehicles").update(fields).eq("id", mine.id).select("id").maybeSingle()
    : await supabase
        .from("vehicles")
        .insert({ ...fields, driver_id: userId, year: new Date().getFullYear() })
        .select("id")
        .maybeSingle();

  if (error || !data) {
    return {
      ok: false,
      error:
        error?.code === "23505"
          ? "That plate is already registered to another account."
          : "Couldn't save that car. Try again.",
    };
  }

  revalidatePath("/profile");
  revalidatePath("/publish");
  return { ok: true, car: { id: data.id as string, make, model, plate, color, seats: input.seats } };
}

/** Records how many seats a car the driver already has, with the driver's seat in them. */
export async function saveCarSeatsAction(input: {
  plate: string;
  seats: number;
}): Promise<{ ok: true } | { ok: false; error: string }> {
  if (!isCarSeats(input.seats)) return { ok: false, error: SEATS_ERROR };

  const supabase = await createClient();
  const userId = await currentUserId(supabase);
  if (!userId) return { ok: false, error: "Session expired. Sign in again." };

  const rows = await fetchMyVehicleRows(supabase);
  const mine = rows ? findByPlate(rows, input.plate) : null;
  if (!mine) return { ok: false, error: "Couldn't save that. Try again." };

  const { data, error } = await supabase
    .from("vehicles")
    .update({ seat_capacity: input.seats, seats_confirmed_at: new Date().toISOString() })
    .eq("id", mine.id)
    .eq("driver_id", userId)
    .select("id")
    .maybeSingle();

  if (error || !data) return { ok: false, error: "Couldn't save that. Try again." };

  revalidatePath("/profile");
  revalidatePath("/publish");
  return { ok: true };
}

export async function deleteCarAction(id: string): Promise<{ ok: true } | { ok: false; error: string }> {
  const supabase = await createClient();
  const userId = await currentUserId(supabase);
  if (!userId) return { ok: false, error: "Session expired. Sign in again." };

  const { error } = await supabase.from("vehicles").delete().eq("id", id).eq("driver_id", userId);
  if (error) {
    return {
      ok: false,
      error:
        error.code === "23503"
          ? "This car is on one of your rides."
          : "Couldn't remove that car. Try again.",
    };
  }

  revalidatePath("/profile");
  revalidatePath("/publish");
  return { ok: true };
}
