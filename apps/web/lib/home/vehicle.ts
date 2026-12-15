import type { SupabaseClient } from "@supabase/supabase-js";
import { isCarSeats } from "@kipita/shared";

export const VEHICLE_BUCKET = "vehicle-media";

const MAX_BYTES = 5 * 1024 * 1024;
const MAX_EDGE = 1600;
const QUALITY = 0.84;

export type VehicleUpload =
  | { ok: true; url: string; path: string }
  | { ok: false; error: string };

function loadImage(file: File): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file);
    const img = new Image();
    img.onload = () => {
      URL.revokeObjectURL(url);
      resolve(img);
    };
    img.onerror = () => {
      URL.revokeObjectURL(url);
      reject(new Error("Could not read that image"));
    };
    img.src = url;
  });
}

export async function downscale(file: File): Promise<Blob> {
  try {
    const img = await loadImage(file);
    const scale = Math.min(1, MAX_EDGE / Math.max(img.width, img.height));
    if (scale === 1 && file.size <= MAX_BYTES) return file;

    const canvas = document.createElement("canvas");
    canvas.width = Math.round(img.width * scale);
    canvas.height = Math.round(img.height * scale);

    const ctx = canvas.getContext("2d");
    if (!ctx) return file;
    ctx.drawImage(img, 0, 0, canvas.width, canvas.height);

    const blob = await new Promise<Blob | null>((resolve) =>
      canvas.toBlob(resolve, "image/jpeg", QUALITY),
    );
    return blob ?? file;
  } catch {
    return file;
  }
}

export async function uploadVehiclePhoto(
  supabase: SupabaseClient,
  file: File,
  userId: string,
): Promise<VehicleUpload> {
  if (!/^image\/(jpeg|png|webp)$/.test(file.type)) {
    return { ok: false, error: "Use a JPG, PNG or WebP photo." };
  }

  const blob = await downscale(file);
  if (blob.size > MAX_BYTES) {
    return { ok: false, error: "Photo too large. Max 5MB." };
  }

  const ext = blob.type === "image/jpeg" ? "jpg" : blob.type.split("/")[1];
  const path = `${userId}/${crypto.randomUUID()}.${ext}`;

  const { error } = await supabase.storage
    .from(VEHICLE_BUCKET)
    .upload(path, blob, { contentType: blob.type, upsert: false });
  if (error) return { ok: false, error: "Upload failed. Try again." };

  const { data } = supabase.storage.from(VEHICLE_BUCKET).getPublicUrl(path);
  return { ok: true, url: data.publicUrl, path };
}

export async function removeVehiclePhoto(
  supabase: SupabaseClient,
  path: string,
): Promise<void> {
  try {
    await supabase.storage.from(VEHICLE_BUCKET).remove([path]);
  } catch {
    /* the post already failed; nothing the driver can do */
  }
}

export type DriverVehicle = {
  id: string;
  make: string | null;
  model: string | null;
  color: string | null;
  plate_number: string | null;
  image_url: string | null;
  /** seats with the driver's seat in them; only the driver's answer when `seats_confirmed_at` is set */
  seat_capacity?: number | null;
  seats_confirmed_at?: string | null;
};

/**
 * The signed-in driver's own cars, newest first, or null when the lookup fails. Plates, registration and
 * insurance are not readable from the `vehicles` table (migration 096), so this asks `my_vehicles()`,
 * which only ever returns the caller's own rows.
 */
export async function fetchMyVehicleRows(supabase: SupabaseClient): Promise<DriverVehicle[] | null> {
  const { data, error } = await supabase.rpc("my_vehicles");
  if (error || !Array.isArray(data)) return null;
  return data as DriverVehicle[];
}

const plateKey = (plate: string | null | undefined) => (plate ?? "").trim().toUpperCase();

/** The car with this number plate, in a driver's own list. */
export function findByPlate<T extends { plate_number: string | null }>(
  rows: readonly T[],
  plate: string,
): T | null {
  const wanted = plateKey(plate);
  if (!wanted) return null;
  return rows.find((row) => plateKey(row.plate_number) === wanted) ?? null;
}

export async function fetchMyVehicle(supabase: SupabaseClient): Promise<DriverVehicle | null> {
  const rows = await fetchMyVehicleRows(supabase);
  return rows?.[0] ?? null;
}

export type GarageCar = {
  id: string;
  make: string;
  model: string;
  plate: string;
  color: string;
  /** seats in the car with the driver's seat in them, or null until the driver has said */
  seats: number | null;
};

export function toGarageCar(row: DriverVehicle): GarageCar | null {
  const plate = row.plate_number?.trim() ?? "";
  if (plate.length < 4 || /^pending/i.test(plate)) return null;
  const color = row.color?.trim() ?? "";
  return {
    id: row.id,
    make: row.make?.trim() ?? "",
    model: row.model?.trim() ?? "",
    plate,
    color: /^unspecified$/i.test(color) ? "" : color,
    // The stored count is only the default until the driver has answered.
    seats: row.seats_confirmed_at && isCarSeats(row.seat_capacity) ? row.seat_capacity : null,
  };
}

export function toGarageCars(rows: readonly DriverVehicle[]): GarageCar[] {
  return rows.map(toGarageCar).filter((c): c is GarageCar => c !== null);
}

export async function fetchMyCars(supabase: SupabaseClient): Promise<GarageCar[]> {
  const rows = await fetchMyVehicleRows(supabase);
  return rows ? toGarageCars(rows) : [];
}
