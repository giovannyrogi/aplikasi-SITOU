"use client";

import { Box } from "@mui/material";
import dayjs from "dayjs";
import AppIconTile from "@/app/components/icons/AppIconTile";
import CompactInfoChip from "@/app/components/chips/CompactInfoChip";
import FontStyle from "@/app/components/font-style/FontStyle";
import { hoursLabel } from "@/lib/work-schedules/dailyAdjustment.mjs";

/** Same assignment facts and presentation in desktop cells and mobile cards. */
export default function EmployeeScheduleSummary({ assignments, adjustment, today, error }) {
  if (!today)
    return (
      <FontStyle fontSize={14} color="text.secondary">
        {error ? "Jadwal belum dapat ditampilkan." : "Memuat jadwal..."}
      </FontStyle>
    );
  const available = (assignments || []).filter((assignment) => !assignment.cancelled);
  const current = available.find(
    (assignment) => assignment.from <= today && (!assignment.until || assignment.until >= today),
  );
  const upcoming = available
    .filter((assignment) => assignment.from > today)
    .sort((a, b) => a.from.localeCompare(b.from))[0];
  const schedule = current || upcoming;
  if (!schedule && !adjustment)
    return (
      <Box sx={{ display: "flex", minWidth: 0 }}>
        <CompactInfoChip label="Belum diatur" tone="warning" wrap />
      </Box>
    );
  return (
    <Box sx={{ display: "flex", alignItems: "center", gap: 1.5, minWidth: 0 }}>
      <AppIconTile
        icon="solar:calendar-date-bold-duotone"
        tone={adjustment?.date === today || !current ? "info" : "success"}
        size={32}
        iconSize={18}
      />
      <Box sx={{ minWidth: 0, display: "grid", gap: 0.75 }}>
        {adjustment?.date === today && <AdjustmentDetails adjustment={adjustment} today={today} />}
        {current && (
          <FontStyle fontSize={14} fontWeight={500}>
            {adjustment?.date === today
              ? `Jadwal rutin · ${current.patternName}`
              : current.patternName}
          </FontStyle>
        )}
        {upcoming && (
          <Box sx={{ display: "grid", gap: 0.25 }}>
            <FontStyle fontSize={14} fontWeight={500}>
              {upcoming.patternName}
            </FontStyle>
            <FontStyle fontSize={13} color="text.secondary">
              Mulai {dayjs(upcoming.from).format("D MMM YYYY")}
            </FontStyle>
          </Box>
        )}
        {adjustment?.date > today && <AdjustmentDetails adjustment={adjustment} today={today} />}
      </Box>
    </Box>
  );
}

function AdjustmentDetails({ adjustment, today }) {
  return (
    <Box sx={{ display: "grid", gap: 0.5, justifyItems: "start" }}>
      <CompactInfoChip
        tone="info"
        wrap
        label={
          adjustment.date === today
            ? "Perubahan hari ini"
            : `Perubahan ${dayjs(adjustment.date).format("D MMM YYYY")}`
        }
      />
      {adjustment.hours.length ? (
        adjustment.hours.map((rules, index) => (
          <FontStyle key={index} fontSize={14} fontWeight={600}>
            {hoursLabel(rules)}
          </FontStyle>
        ))
      ) : (
        <FontStyle fontSize={14}>Hari libur</FontStyle>
      )}
    </Box>
  );
}
