import {
  isValidNithRollNumber,
  parseRollNumber,
} from '../utils/rollNumber';
import {
  cacheResultSchema,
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
    expect(parseRollNumber('25xyz999')).toEqual({
      batch: '25',
      programme: 'Unknown',
      branch: 'Unknown',
    });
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
});
