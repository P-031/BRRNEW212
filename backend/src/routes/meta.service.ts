import { getOrSet } from "../db/redisCache";
import { farmerIdsForList } from "../plot/plotAccess";
import { cutStatuses, taskKindByName } from "../plot/serialize";
import type { AuthUser } from "../auth/types";
import { ok } from "./field/shared/reply";
import { listRecentPlots, loadOptionsAndPlaces } from "./meta.repository";

export async function metaOptions(user: AuthUser) {
  const [options, places] = await getOrSet("fromOption+place", () => loadOptionsAndPlaces());

  const labels = (group: string) => options.filter((row) => row.group === group).map((row) => row.label);
  const canePlantModes = labels("canePlantModes");
  const locations: Record<string, Record<string, Record<string, string[]>>> = {};
  for (const place of places) {
    const districts = (locations[place.province] ??= {});
    const subdistricts = (districts[place.district] ??= {});
    (subdistricts[place.subdistrict] ??= []).push(place.village);
  }
  const farmerIds = await farmerIdsForList(user, undefined);
  const prevPlots = farmerIds.length === 0 ? [] : await listRecentPlots(farmerIds);

  return ok({
    productionYears: labels("productionYears"),
    projects: labels("projects"),
    caneGroups: labels("caneGroups"),
    zones: labels("zones"),
    caneTypes: labels("caneTypes"),
    caneVarieties: labels("caneVarieties"),
    ownerships: labels("ownerships"),
    terrains: labels("terrains"),
    lossOptions: labels("lossOptions"),
    plotStatuses: labels("plotStatuses"),
    plotRequestTypes: labels("plotRequestTypes"),
    parcelStatuses: labels("parcelStatuses"),
    riskLevels: labels("riskLevels"),
    organicFertilizerTypes: labels("organicFertilizerTypes"),
    diseaseTypes: labels("diseaseTypes"),
    pestTypes: labels("pestTypes"),
    fertilizerFormulas: labels("fertilizerFormulas"),
    canePlantModes,
    caneTypesByMode: Object.fromEntries(canePlantModes.map((mode: string) => [mode, labels(`caneTypesByMode:${mode}`)])),
    projectCriteria: labels("projectCriteria").map((name: string) => ({
      name,
      required: false,
      options: [] as string[],
    })),
    taskKinds: Object.keys(taskKindByName),
    cutStatuses: [...cutStatuses],
    confirmStatuses: ["ยืนยันแล้ว", "แก้ไขแปลง"],
    provinces: Object.keys(locations),
    locations,
    prevPlots: prevPlots.map((plot) => ({ code: plot.id, name: plot.name })),
  });
}
