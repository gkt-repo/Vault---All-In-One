import {
  isUgYearRankProgramme,
  isValidNithRollNumber,
  normalizeBranchName,
  parseRollNumber,
  resolveYearRankCohortLabel,
  UG_YEAR_RANK_LABEL,
} from '../utils/rollNumber';
import {
  cachedRollsQuerySchema,
  cacheResultSchema,
  rankingsQuerySchema,
  rollNoParamSchema,
} from '../modules/results/result.dto';

describe('rollNumber parser and validator', () => {
  it('accepts supported NITH batch prefixes through 27 and rejects older ones', () => {
    expect(isValidNithRollNumber('21bce001')).toBe(true);
    expect(isValidNithRollNumber('25bcs042')).toBe(true);
    expect(isValidNithRollNumber('26bma012')).toBe(true);
    expect(isValidNithRollNumber('27dcs003')).toBe(true);
    expect(isValidNithRollNumber('17bcs001')).toBe(false);
    expect(isValidNithRollNumber('abc')).toBe(false);
  });

  it('parses longest matching branch codes accurately', () => {
    expect(parseRollNumber('24bche015')).toEqual({
      batch: '24',
      programme: 'B.Tech',
      branch: 'Chemical Engineering',
    });
    expect(parseRollNumber('26bma007')).toEqual({
      batch: '26',
      programme: 'B.Tech',
      branch: 'Mathematics & Scientific Computing',
    });
    expect(parseRollNumber('26dcs001')).toEqual({
      batch: '26',
      programme: 'Dual Degree',
      branch: 'Computer Science & Engineering',
    });
    expect(parseRollNumber('24bec001')).toEqual({
      batch: '24',
      programme: 'B.Tech',
      branch: 'Electronics & Communication Engineering',
    });
    expect(parseRollNumber('24mba001')).toEqual({
      batch: '24',
      programme: 'MBA',
      branch: 'Management',
    });
    expect(parseRollNumber('24mb002')).toEqual({
      batch: '24',
      programme: 'MBA',
      branch: 'Management',
    });
    expect(parseRollNumber('24mcy003')).toEqual({
      batch: '24',
      programme: 'M.Sc',
      branch: 'Chemistry',
    });
    expect(parseRollNumber('24mma004')).toEqual({
      batch: '24',
      programme: 'M.Sc',
      branch: 'Mathematics',
    });
    expect(parseRollNumber('24mph005')).toEqual({
      batch: '24',
      programme: 'M.Sc',
      branch: 'Physics',
    });
    expect(parseRollNumber('24mp006')).toEqual({
      batch: '24',
      programme: 'M.Sc',
      branch: 'Physics',
    });
    expect(parseRollNumber('25xyz999')).toEqual({
      batch: '25',
      programme: 'Unknown',
      branch: 'Unknown',
    });
  });

  it('normalizes known duplicate branch name aliases to canonical names', () => {
    expect(normalizeBranchName('Mathematics & Computing')).toBe(
      'Mathematics & Scientific Computing',
    );
    expect(normalizeBranchName('  material   science  ')).toBe(
      'Material Science & Engineering',
    );
    expect(normalizeBranchName('Civil Engineering')).toBe('Civil Engineering');
  });

  it('groups B.Tech, Dual Degree, and B.Arch into one year-ranking cohort while keeping M.Tech separate', () => {
    expect(isUgYearRankProgramme('B.Tech')).toBe(true);
    expect(isUgYearRankProgramme('Dual Degree')).toBe(true);
    expect(isUgYearRankProgramme('B.Arch')).toBe(true);
    expect(isUgYearRankProgramme('  b.arch ')).toBe(true);
    expect(isUgYearRankProgramme('M.Tech')).toBe(false);
    expect(isUgYearRankProgramme('M.Sc')).toBe(false);
    expect(resolveYearRankCohortLabel('B.Tech')).toBe(UG_YEAR_RANK_LABEL);
    expect(resolveYearRankCohortLabel('Dual Degree')).toBe(UG_YEAR_RANK_LABEL);
    expect(resolveYearRankCohortLabel('B.Arch')).toBe(UG_YEAR_RANK_LABEL);
    expect(resolveYearRankCohortLabel('M.Tech')).toBe('M.Tech');
  });
});

describe('result DTO schemas', () => {
  const validSubject = {
    subjectCode: 'CS-401',
    subjectName: 'Major Project',
    credits: 12,
    grade: 'A+',
    gradePoints: 120,
  };

  it('normalizes rollNo, drops blank branch/programme, and accepts high-credit projects', () => {
    const parsed = cacheResultSchema.parse({
      rollNo: ' 26bcs001 ',
      name: 'Alice',
      branch: '   ',
      programme: '',
      cgpa: 9.1,
      sgpa: 9.2,
      semester: 7,
      subjects: [validSubject],
    });

    expect(parsed.rollNo).toBe('26BCS001');
    expect(parsed.branch).toBeUndefined();
    expect(parsed.programme).toBeUndefined();
  });

  it('rejects unsupported roll prefixes and malformed characters', () => {
    expect(() =>
      cacheResultSchema.parse({
        rollNo: '17BCS001',
        name: 'Bob',
        cgpa: 8.5,
        sgpa: 8.5,
        semester: 4,
        subjects: [validSubject],
      }),
    ).toThrow();

    expect(() =>
      rollNoParamSchema.parse({ rollNo: '24BCS/001' }),
    ).toThrow();
  });

  it('validates optional freshDays query param on cached-rolls', () => {
    expect(
      cachedRollsQuerySchema.parse({ prefix: '24bma', after: '1', freshDays: '30' }),
    ).toEqual({ prefix: '24BMA', after: 1, freshDays: 30 });
    expect(() =>
      cachedRollsQuerySchema.parse({ prefix: '24bma', freshDays: '0' }),
    ).toThrow();
  });

  it('validates rankings query params for branch and year scopes', () => {
    expect(
      rankingsQuerySchema.parse({
        scope: 'branch',
        batch: '24',
        branch: ' Computer Science & Engineering ',
        programme: ' B.Tech ',
      }),
    ).toEqual({
      scope: 'branch',
      batch: '24',
      branch: 'Computer Science & Engineering',
      programme: 'B.Tech',
    });

    expect(
      rankingsQuerySchema.parse({
        scope: 'year',
        batch: '24',
      }),
    ).toEqual({
      scope: 'year',
      batch: '24',
    });

    expect(() =>
      rankingsQuerySchema.parse({
        scope: 'branch',
        batch: '24',
        branch: 'Computer Science & Engineering',
      }),
    ).toThrow();

    expect(() =>
      rankingsQuerySchema.parse({
        scope: 'branch',
        batch: '24',
        programme: 'B.Tech',
      }),
    ).toThrow();

    expect(() =>
      rankingsQuerySchema.parse({
        scope: 'year',
        batch: '2024',
      }),
    ).toThrow();
  });
});
