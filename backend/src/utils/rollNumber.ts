/**
 * Roll number parser for NIT Hamirpur.
 *
 * NITH roll numbers follow the convention:
 *   YY + BRANCH_CODE + SERIAL
 *   e.g. "21BCE001"  →  batch: "21", programme: "B.Tech", branch: "Civil Engineering"
 *        "22ECE042"  →  batch: "22", programme: "B.Tech", branch: "ECE"
 *
 * The valid year prefixes are 18–27 (source: college_models.dart).
 *
 * NOTE: The exact branch code mapping is approximate. The cache endpoint
 * receives the branch/programme values parsed from the actual result page
 * by the Flutter JS extractor, which is more accurate. This parser is
 * a fallback and is used to infer values when they are not provided.
 *
 * Update BRANCH_MAP whenever new codes are discovered.
 */

export interface ParsedRollNumber {
  batch: string;      // 2-digit year prefix, e.g. "21"
  programme: string;  // e.g. "B.Tech"
  branch: string;     // e.g. "Civil Engineering"
}

/**
 * Known roll number code → programme/branch mappings.
 * Codes are matched against the substring after the 2-digit year prefix.
 * Longer codes are matched first to avoid partial matches.
 */
const BRANCH_MAP: Array<{ code: string; programme: string; branch: string }> = [
  // B.Tech — common NITH codes
  { code: 'BCE',  programme: 'B.Tech', branch: 'Civil Engineering' },
  { code: 'BEE',  programme: 'B.Tech', branch: 'Electrical Engineering' },
  { code: 'BME',  programme: 'B.Tech', branch: 'Mechanical Engineering' },
  { code: 'BCS',  programme: 'B.Tech', branch: 'Computer Science & Engineering' },
  { code: 'BEC',  programme: 'B.Tech', branch: 'Electronics & Communication Engineering' },
  { code: 'ECE',  programme: 'B.Tech', branch: 'Electronics & Communication Engineering' },
  { code: 'BCHE', programme: 'B.Tech', branch: 'Chemical Engineering' },
  { code: 'BCH',  programme: 'B.Tech', branch: 'Chemical Engineering' },
  { code: 'BIT',  programme: 'B.Tech', branch: 'Information Technology' },
  { code: 'BAR',  programme: 'B.Arch', branch: 'Architecture' },
  { code: 'BMA',  programme: 'B.Tech', branch: 'Mathematics & Scientific Computing' },
  { code: 'BMS',  programme: 'B.Tech', branch: 'Material Science & Engineering' },
  { code: 'BPH',  programme: 'B.Tech', branch: 'Engineering Physics' },
  { code: 'DCS',  programme: 'Dual Degree', branch: 'Computer Science & Engineering' },
  { code: 'DEC',  programme: 'Dual Degree', branch: 'Electronics & Communication Engineering' },
  // M.Tech
  { code: 'MECS', programme: 'M.Tech', branch: 'Computer Science & Engineering' },
  { code: 'MECE', programme: 'M.Tech', branch: 'Electronics & Communication Engineering' },
  { code: 'MCE',  programme: 'M.Tech', branch: 'Civil Engineering' },
  { code: 'MEE',  programme: 'M.Tech', branch: 'Electrical Engineering' },
  { code: 'MME',  programme: 'M.Tech', branch: 'Mechanical Engineering' },
  { code: 'MCS',  programme: 'M.Tech', branch: 'Computer Science & Engineering' },
  // MCA
  { code: 'MCA',  programme: 'MCA',    branch: 'Computer Applications' },
  // MBA
  { code: 'MBA',  programme: 'MBA',    branch: 'Management' },
  { code: 'MB',   programme: 'MBA',    branch: 'Management' },
  // M.Sc
  { code: 'MSC',  programme: 'M.Sc',   branch: 'Sciences' },
  { code: 'MCY',  programme: 'M.Sc',   branch: 'Chemistry' },
  { code: 'MMA',  programme: 'M.Sc',   branch: 'Mathematics' },
  { code: 'MPH',  programme: 'M.Sc',   branch: 'Physics' },
  { code: 'MP',   programme: 'M.Sc',   branch: 'Physics' },
  // Ph.D
  { code: 'PHD',  programme: 'Ph.D',   branch: 'Research' },
];

// Sort by code length descending to match longer codes first
const SORTED_BRANCH_MAP = [...BRANCH_MAP].sort(
  (a, b) => b.code.length - a.code.length,
);

const BRANCH_ALIASES: Record<string, string> = {
  'mathematics & computing': 'Mathematics & Scientific Computing',
  'mathematics and computing': 'Mathematics & Scientific Computing',
  'mathematics and scientific computing': 'Mathematics & Scientific Computing',
  'material science': 'Material Science & Engineering',
  'material science and engineering': 'Material Science & Engineering',
};

/**
 * Programmes that share the same undergraduate year-ranking cohort
 * (same hostels and comparable multi-year degree structure).
 * M.Tech (and other PG/research programmes) are ranked separately.
 */
export const UG_YEAR_RANK_PROGRAMMES = [
  'B.Tech',
  'Dual Degree',
  'B.Arch',
] as const;

export const UG_YEAR_RANK_LABEL = 'B.Tech, Dual Degree & B.Arch';

const UG_YEAR_RANK_SET = new Set<string>(
  UG_YEAR_RANK_PROGRAMMES.map((p) => p.toLowerCase()),
);

/**
 * Returns true when a programme belongs to the shared UG year-ranking list
 * (`B.Tech`, `Dual Degree`, `B.Arch`).
 */
export function isUgYearRankProgramme(programme: string): boolean {
  return UG_YEAR_RANK_SET.has(programme.trim().toLowerCase());
}

/**
 * Maps a programme name to the display label for its year-ranking cohort.
 */
export function resolveYearRankCohortLabel(programme: string): string {
  const trimmed = programme.trim();
  return isUgYearRankProgramme(trimmed) ? UG_YEAR_RANK_LABEL : trimmed;
}

/**
 * Normalizes known branch name aliases to the canonical DB representation.
 */
export function normalizeBranchName(rawBranch: string): string {
  const collapsed = rawBranch.trim().replace(/\s+/g, ' ');
  return BRANCH_ALIASES[collapsed.toLowerCase()] ?? collapsed;
}

/** Valid batch year prefixes as defined in college_models.dart. */
const VALID_PREFIXES = ['18', '19', '20', '21', '22', '23', '24', '25', '26', '27'];

/**
 * Returns true if the roll number has a valid NITH year prefix.
 * Does NOT validate the full format — that is done by the Zod DTO.
 */
export function isValidNithRollNumber(rollNo: string): boolean {
  const normalized = rollNo.toUpperCase().replace(/\s+/g, '');
  return normalized.length >= 4 && VALID_PREFIXES.some((p) => normalized.startsWith(p));
}

/**
 * Parses a NITH roll number into its constituent parts.
 *
 * Returns best-effort values. If the branch code is unrecognised,
 * programme and branch are set to "Unknown".
 */
export function parseRollNumber(rawRollNo: string): ParsedRollNumber {
  const rollNo = rawRollNo.toUpperCase().replace(/\s+/g, '');

  const batch = rollNo.substring(0, 2);
  const codeStr = rollNo.substring(2); // everything after the year

  for (const entry of SORTED_BRANCH_MAP) {
    if (codeStr.startsWith(entry.code)) {
      return { batch, programme: entry.programme, branch: entry.branch };
    }
  }

  return { batch, programme: 'Unknown', branch: 'Unknown' };
}
