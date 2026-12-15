"use client";

import { useSearchParams } from "next/navigation";
import { useSyncExternalStore } from "react";
import { readPrefill, type SavedCar } from "./draft";
import { PublishMobile } from "./PublishMobile";
import { PublishSkeleton } from "./PublishSkeleton";
import { PublishWeb } from "./PublishWeb";

const QUERY = "(max-width: 899px)";

function subscribe(onChange: () => void) {
  const list = window.matchMedia(QUERY);
  list.addEventListener("change", onChange);
  return () => list.removeEventListener("change", onChange);
}

export function PublishSurface({
  savedCars,
  driverName,
  userId,
}: {
  savedCars: SavedCar[];
  driverName: string;
  userId: string;
}) {
  const phone = useSyncExternalStore<boolean | null>(
    subscribe,
    () => window.matchMedia(QUERY).matches,
    () => null,
  );

  const prefill = readPrefill(useSearchParams());

  if (phone === null) return <PublishSkeleton />;
  return phone ? (
    <PublishMobile
      userId={userId}
      savedCars={savedCars}
      prefill={prefill}
    />
  ) : (
    <PublishWeb
      userId={userId}
      savedCars={savedCars}
      driverName={driverName}
      prefill={prefill}
    />
  );
}
