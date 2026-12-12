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
  // M.Sc
  { code: 'MSC',  programme: 'M.Sc',   branch: 'Sciences' },
  // Ph.D
  { code: 'PHD',  programme: 'Ph.D',   branch: 'Research' },
];

// Sort by code length descending to match longer codes first
const SORTED_BRANCH_MAP = [...BRANCH_MAP].sort(
  (a, b) => b.code.length - a.code.length,
);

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
