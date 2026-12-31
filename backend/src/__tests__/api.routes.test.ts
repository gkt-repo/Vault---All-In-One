import { AddressInfo } from 'net';
import { Server } from 'http';

interface MockStudent {
  rollNo: string;
  name: string;
  branch: string;
  programme: string;
  batch: string;
  latestSemester: number;
  cgpa: number;
  sgpa: number;
  updatedAt?: Date;
}

const studentStore = new Map<string, MockStudent>();

const mockTx = {
  $connect: jest.fn().mockResolvedValue(undefined),
  $disconnect: jest.fn().mockResolvedValue(undefined),
  student: {
    findUnique: jest.fn(async ({ where }: { where: { rollNo: string } }) => {
      return studentStore.get(where.rollNo) ?? null;
    }),
    findMany: jest.fn(
      async ({
        where,
      }: {
        where?: {
          rollNo?: { startsWith?: string };
          updatedAt?: { gte?: Date };
        };
      }) => {
        const prefix = where?.rollNo?.startsWith ?? '';
        const minUpdatedAt = where?.updatedAt?.gte;
        return [...studentStore.values()]
          .filter((s) => s.rollNo.startsWith(prefix))
          .filter(
            (s) =>
              !minUpdatedAt ||
              (s.updatedAt !== undefined && s.updatedAt >= minUpdatedAt),
          )
          .sort((a, b) => a.rollNo.localeCompare(b.rollNo))
          .map((s) => ({ rollNo: s.rollNo }));
      },
    ),
    upsert: jest.fn(
      async ({
        where,
        create,
        update,
      }: {
        where: { rollNo: string };
        create: MockStudent;
        update: Partial<MockStudent>;
      }) => {
        const existing = studentStore.get(where.rollNo);
        const next: MockStudent = existing
          ? { ...existing, ...update }
          : create;
        studentStore.set(where.rollNo, next);
        return next;
      },
    ),
    delete: jest.fn(async ({ where }: { where: { rollNo: string } }) => {
      const existed = studentStore.get(where.rollNo);
      if (!existed) throw new Error('P2025');
      studentStore.delete(where.rollNo);
      return existed;
    }),
    count: jest.fn(async () => studentStore.size),
  },
  semesterResult: {
    upsert: jest.fn(async () => ({ id: 1 })),
  },
  subject: {
    deleteMany: jest.fn(async () => ({ count: 0 })),
    createMany: jest.fn(async () => ({ count: 0 })),
  },
  $queryRaw: jest.fn<Promise<unknown[]>, unknown[]>(async () => []),
};

const mockPrisma = {
  ...mockTx,
  $transaction: jest.fn(async (cb: (tx: typeof mockTx) => Promise<unknown>) =>
    cb(mockTx),
  ),
};

async function withServer(
  envOverrides: Record<string, string | undefined>,
  run: (baseUrl: string) => Promise<void>,
): Promise<void> {
  jest.resetModules();
  process.env.DATABASE_URL = 'postgresql://test:test@localhost:5432/test';
  process.env.NODE_ENV = 'test';
  process.env.RATE_LIMIT_MAX = '100';
  process.env.CACHE_RATE_LIMIT_MAX = '60';
  for (const [k, v] of Object.entries(envOverrides)) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }

  jest.doMock('dotenv/config', () => ({}));
  jest.doMock('../config/database', () => ({
    __esModule: true,
    default: mockPrisma,
  }));

  // eslint-disable-next-line @typescript-eslint/no-require-imports
  const { app } = require('../app') as typeof import('../app');
  const server: Server = await new Promise((resolve) => {
    const s = app.listen(0, () => resolve(s));
  });
  try {
    const { port } = server.address() as AddressInfo;
    await run(`http://127.0.0.1:${port}`);
  } finally {
    await new Promise<void>((resolve) => server.close(() => resolve()));
  }
}

describe('backend API routes & middleware', () => {
  beforeEach(() => {
    studentStore.clear();
    jest.clearAllMocks();
  });

  it('fails closed on admin endpoint when ADMIN_API_KEY is unset and verifies key when set', async () => {
    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const res = await fetch(`${baseUrl}/api/admin/recompute-ranks`, {
          method: 'POST',
        });
        expect(res.status).toBe(503);
      },
    );

    await withServer(
      { ADMIN_API_KEY: 'top-secret-admin-key', RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const unauth = await fetch(`${baseUrl}/api/admin/recompute-ranks`, {
          method: 'POST',
        });
        expect(unauth.status).toBe(401);

        const wrong = await fetch(`${baseUrl}/api/admin/recompute-ranks`, {
          method: 'POST',
          headers: { 'x-api-key': 'wrong' },
        });
        expect(wrong.status).toBe(401);

        const ok = await fetch(`${baseUrl}/api/admin/recompute-ranks`, {
          method: 'POST',
          headers: { Authorization: 'Bearer top-secret-admin-key' },
        });
        expect(ok.status).toBe(200);
        const json = (await ok.json()) as { success: boolean };
        expect(json.success).toBe(true);
      },
    );
  });

  it('protects result writes when RESULT_API_KEY is set and avoids downgrading latestSemester', async () => {
    await withServer(
      { RESULT_API_KEY: 'write-secret', ADMIN_API_KEY: undefined },
      async (baseUrl) => {
        const payloadSem5 = {
          rollNo: '26BCS001',
          name: 'Alice',
          cgpa: 9.1,
          sgpa: 9.4,
          semester: 5,
          subjects: [
            {
              subjectCode: 'CS-301',
              subjectName: 'Algorithms',
              credits: 4,
              grade: 'A+',
              gradePoints: 40,
            },
          ],
        };

        const rejected = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payloadSem5),
        });
        expect(rejected.status).toBe(401);

        const savedSem5 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': 'write-secret',
          },
          body: JSON.stringify(payloadSem5),
        });
        expect(savedSem5.status).toBe(201);
        expect(studentStore.get('26BCS001')?.latestSemester).toBe(5);
        expect(studentStore.get('26BCS001')?.cgpa).toBe(9.1);

        // Older semester submission should not downgrade latestSemester / cgpa
        const savedSem3 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': 'write-secret',
          },
          body: JSON.stringify({
            ...payloadSem5,
            semester: 3,
            cgpa: 8.2,
            sgpa: 8.0,
          }),
        });
        expect(savedSem3.status).toBe(201);
        expect(studentStore.get('26BCS001')?.latestSemester).toBe(5);
        expect(studentStore.get('26BCS001')?.cgpa).toBe(9.1);

        const refreshUnauthorized = await fetch(
          `${baseUrl}/api/results/26BCS001/refresh`,
          { method: 'POST' },
        );
        expect(refreshUnauthorized.status).toBe(401);

        const refreshOk = await fetch(
          `${baseUrl}/api/results/26BCS001/refresh`,
          {
            method: 'POST',
            headers: { 'x-api-key': 'write-secret' },
          },
        );
        expect(refreshOk.status).toBe(200);
        expect(studentStore.has('26BCS001')).toBe(false);
      },
    );
  });

  it('returns consistent 400 and 404 shapes and health check ok', async () => {
    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const health = await fetch(`${baseUrl}/health`);
        expect(health.status).toBe(200);

        const badRoll = await fetch(`${baseUrl}/api/results/invalid!roll`);
        expect(badRoll.status).toBe(400);

        const missingRoute = await fetch(`${baseUrl}/api/nonexistent`);
        expect(missingRoute.status).toBe(404);
      },
    );
  });

  it('returns sorted cached roll numbers for GET /api/results/cached-rolls with exact prefix and numeric after', async () => {
    for (const rollNo of [
      '24BCH001',
      '24BCH002',
      '24BCH010',
      '24BCH100',
      '24BCHE005',
      '24BCS003',
    ]) {
      studentStore.set(rollNo, {
        rollNo,
        name: 'Student',
        branch: 'Chemical Engineering',
        programme: 'B.Tech',
        batch: '24',
        latestSemester: 5,
        cgpa: 8.0,
        sgpa: 8.0,
      });
    }

    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const res = await fetch(
          `${baseUrl}/api/results/cached-rolls?prefix=24bch&after=1`,
        );
        expect(res.status).toBe(200);
        const body = (await res.json()) as {
          prefix: string;
          after: number;
          cachedRolls: string[];
        };
        expect(body).toEqual({
          prefix: '24BCH',
          after: 1,
          cachedRolls: ['24BCH002', '24BCH010', '24BCH100'],
        });

        const invalid = await fetch(
          `${baseUrl}/api/results/cached-rolls?prefix=bad!`,
        );
        expect(invalid.status).toBe(400);
      },
    );
  });

  it('returns branch and year rankings immediately without cohort size thresholds', async () => {
    const onlyStudent: MockStudent = {
      rollNo: '24BCS001',
      name: 'Solo Student',
      branch: 'Computer Science & Engineering',
      programme: 'B.Tech',
      batch: '24',
      latestSemester: 1,
      cgpa: 9.1,
      sgpa: 9.1,
    };
    studentStore.set(onlyStudent.rollNo, onlyStudent);
    mockTx.student.findUnique.mockResolvedValueOnce({
      ...onlyStudent,
      semesterResults: [],
    } as MockStudent);
    mockTx.$queryRaw.mockResolvedValueOnce([
      { roll_no: '24BCS001', branch_rank: BigInt(1), year_rank: BigInt(1) },
    ]);

    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const res = await fetch(`${baseUrl}/api/results/24BCS001`);
        expect(res.status).toBe(200);
        const body = (await res.json()) as {
          cached: boolean;
          source: string;
          data: { rankings: { branchRank: number; yearRank: number } };
        };
        expect(body.cached).toBe(true);
        expect(body.source).toBe('CACHE');
        expect(body.data.rankings).toEqual({ branchRank: 1, yearRank: 1 });
        expect(mockTx.student.count).not.toHaveBeenCalled();
        expect(mockTx.$queryRaw).toHaveBeenCalledTimes(1);
      },
    );
  });

  it('normalizes branch aliases and replaces Unknown with inferred roll metadata on cache write', async () => {
    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const basePayload = {
          name: 'Student',
          cgpa: 8.5,
          sgpa: 8.6,
          semester: 2,
          subjects: [
            {
              subjectCode: 'MA-101',
              subjectName: 'Calculus',
              credits: 4,
              grade: 'A',
              gradePoints: 36,
            },
          ],
        };

        const r1 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            ...basePayload,
            rollNo: '24BMA010',
            branch: 'Mathematics & Computing',
            programme: 'B.Tech',
          }),
        });
        const r2 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            ...basePayload,
            rollNo: '24BMS010',
            branch: 'Material Science',
            programme: 'B.Tech',
          }),
        });
        const r3 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            ...basePayload,
            rollNo: '24BEC010',
            branch: 'Unknown',
            programme: 'Unknown',
          }),
        });

        expect(r1.status).toBe(201);
        expect(r2.status).toBe(201);
        expect(r3.status).toBe(201);

        expect(studentStore.get('24BMA010')?.branch).toBe(
          'Mathematics & Scientific Computing',
        );
        expect(studentStore.get('24BMS010')?.branch).toBe(
          'Material Science & Engineering',
        );
        expect(studentStore.get('24BEC010')?.branch).toBe(
          'Electronics & Communication Engineering',
        );
        expect(studentStore.get('24BEC010')?.programme).toBe('B.Tech');
      },
    );
  });

  it('partitions branch_rank and year_rank by programme, returns cache miss on deleted race, and rejects malformed JSON with 400', async () => {
    const onlyStudent: MockStudent = {
      rollNo: '24DCS001',
      name: 'Dual Student',
      branch: 'Computer Science & Engineering',
      programme: 'Dual Degree',
      batch: '24',
      latestSemester: 5,
      cgpa: 8.8,
      sgpa: 9.0,
    };
    studentStore.set(onlyStudent.rollNo, onlyStudent);

    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        // 1. Deleted between findUnique and ranking query -> cache miss (not rank #1)
        mockTx.student.findUnique.mockResolvedValueOnce({
          ...onlyStudent,
          semesterResults: [],
        } as MockStudent);
        mockTx.$queryRaw.mockResolvedValueOnce([]);
        const missRes = await fetch(`${baseUrl}/api/results/24DCS001`);
        expect(missRes.status).toBe(200);
        const missBody = (await missRes.json()) as {
          cached: boolean;
          source: string;
        };
        expect(missBody).toEqual({ cached: false, source: 'NITH' });
        const rawSqlArg = mockTx.$queryRaw.mock.calls[0]?.[0] as
          | TemplateStringsArray
          | undefined;
        const rawSqlText = rawSqlArg?.join(' ') ?? '';
        expect(rawSqlText).toContain('PARTITION BY branch, batch, programme');
        expect(rawSqlText).toContain(
          "WHEN programme IN ('B.Tech', 'Dual Degree', 'B.Arch') THEN 'UG'",
        );
        expect(rawSqlText).toContain('ELSE programme');

        // 2. Malformed JSON returns 400 instead of 500
        const badJson = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{bad',
        });
        expect(badJson.status).toBe(400);
      },
    );
  });

  it('does not downgrade latestSemester on semester=0, promotes from pastSemesters, and filters cached-rolls by freshDays', async () => {
    const now = new Date();
    const oldDate = new Date(now.getTime() - 60 * 24 * 60 * 60 * 1000);
    studentStore.set('24BMA001', {
      rollNo: '24BMA001',
      name: 'Fresh',
      branch: 'Mathematics & Scientific Computing',
      programme: 'B.Tech',
      batch: '24',
      latestSemester: 5,
      cgpa: 9.1,
      sgpa: 9.2,
      updatedAt: now,
    });
    studentStore.set('24BMA002', {
      rollNo: '24BMA002',
      name: 'Stale',
      branch: 'Mathematics & Scientific Computing',
      programme: 'B.Tech',
      batch: '24',
      latestSemester: 4,
      cgpa: 8.5,
      sgpa: 8.4,
      updatedAt: oldDate,
    });

    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        const subject = {
          subjectCode: 'MA-301',
          subjectName: 'Algebra',
          credits: 4,
          grade: 'A',
          gradePoints: 36,
        };

        // semester=0 must not downgrade existing sem 5 student
        const zeroSem = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            rollNo: '24BMA001',
            name: 'Fresh',
            cgpa: 0,
            sgpa: 0,
            semester: 0,
            subjects: [subject],
          }),
        });
        expect(zeroSem.status).toBe(201);
        expect(studentStore.get('24BMA001')?.latestSemester).toBe(5);
        expect(studentStore.get('24BMA001')?.cgpa).toBe(9.1);

        // semester=0 with pastSemesters containing sem 5 promotes stale sem 4 student
        const promote = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            rollNo: '24BMA002',
            name: 'Stale',
            cgpa: 8.0,
            sgpa: 8.0,
            semester: 0,
            subjects: [subject],
            pastSemesters: [
              { semester: 5, cgpa: 8.9, sgpa: 9.1, subjects: [subject] },
            ],
          }),
        });
        expect(promote.status).toBe(201);
        expect(studentStore.get('24BMA002')?.latestSemester).toBe(5);
        expect(studentStore.get('24BMA002')?.cgpa).toBe(8.9);

        // freshDays=30 excludes stale row (24BMA002 still has oldDate in mock)
        const freshRes = await fetch(
          `${baseUrl}/api/results/cached-rolls?prefix=24BMA&after=0&freshDays=30`,
        );
        expect(freshRes.status).toBe(200);
        const freshBody = (await freshRes.json()) as { cachedRolls: string[] };
        expect(freshBody.cachedRolls).toEqual(['24BMA001']);
      },
    );
  });

  it('returns ranked student lists for branch and year scopes without hitting /:rollNo', async () => {
    await withServer(
      { ADMIN_API_KEY: undefined, RESULT_API_KEY: undefined },
      async (baseUrl) => {
        mockTx.$queryRaw.mockResolvedValueOnce([
          {
            rank: BigInt(1),
            total_count: BigInt(2),
            roll_no: '24BCS002',
            name: 'Zara Khan',
            branch: 'Computer Science & Engineering',
            programme: 'B.Tech',
            latest_semester: 3,
            cgpa: 9.45,
            sgpa: 9.6,
          },
          {
            rank: BigInt(2),
            total_count: BigInt(2),
            roll_no: '24BCS001',
            name: 'Aarav Sharma',
            branch: 'Computer Science & Engineering',
            programme: 'B.Tech',
            latest_semester: 3,
            cgpa: 9.1,
            sgpa: 9.2,
          },
        ]);

        const branchRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=branch&batch=24&branch=${encodeURIComponent(
            'Computer Science & Engineering',
          )}&programme=B.Tech`,
        );
        expect(branchRes.status).toBe(200);
        const branchBody = (await branchRes.json()) as {
          scope: string;
          batch: string;
          branch: string;
          programme: string;
          total: number;
          entries: Array<{ rank: number; rollNo: string; name: string; cgpa: number }>;
        };
        expect(branchBody).toEqual({
          scope: 'branch',
          batch: '24',
          branch: 'Computer Science & Engineering',
          programme: 'B.Tech',
          total: 2,
          entries: [
            {
              rank: 1,
              rollNo: '24BCS002',
              name: 'Zara Khan',
              branch: 'Computer Science & Engineering',
              programme: 'B.Tech',
              latestSemester: 3,
              cgpa: 9.45,
              sgpa: 9.6,
            },
            {
              rank: 2,
              rollNo: '24BCS001',
              name: 'Aarav Sharma',
              branch: 'Computer Science & Engineering',
              programme: 'B.Tech',
              latestSemester: 3,
              cgpa: 9.1,
              sgpa: 9.2,
            },
          ],
        });
        const branchSql = (
          mockTx.$queryRaw.mock.calls[0]?.[0] as TemplateStringsArray | undefined
        )?.join(' ');
        expect(branchSql).toContain('AND branch =');
        expect(branchSql).toContain('AND programme =');
        expect(branchSql).toContain('ORDER BY cgpa DESC, roll_no ASC');

        mockTx.$queryRaw.mockResolvedValueOnce([
          {
            rank: BigInt(1),
            total_count: BigInt(2),
            roll_no: '24BEC005',
            name: 'Meera Nair',
            branch: 'Electronics & Communication Engineering',
            programme: 'B.Tech',
            latest_semester: 3,
            cgpa: 9.7,
            sgpa: 9.8,
          },
          {
            rank: BigInt(2),
            total_count: BigInt(2),
            roll_no: '24BCS002',
            name: 'Zara Khan',
            branch: 'Computer Science & Engineering',
            programme: 'B.Tech',
            latest_semester: 3,
            cgpa: 9.45,
            sgpa: 9.6,
          },
        ]);

        const yearRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=year&batch=24`,
        );
        expect(yearRes.status).toBe(200);
        const yearBody = (await yearRes.json()) as {
          scope: string;
          batch: string;
          total: number;
          entries: Array<{ rank: number; rollNo: string }>;
        };
        expect(yearBody.scope).toBe('year');
        expect(yearBody.batch).toBe('24');
        expect(yearBody.total).toBe(2);
        expect(yearBody.entries.map((e) => e.rollNo)).toEqual([
          '24BEC005',
          '24BCS002',
        ]);
        const yearSql = (
          mockTx.$queryRaw.mock.calls[1]?.[0] as TemplateStringsArray | undefined
        )?.join(' ');
        expect(yearSql).not.toContain('AND branch =');
        expect(yearSql).not.toContain('AND programme =');

        mockTx.$queryRaw.mockResolvedValueOnce([
          {
            rank: BigInt(1),
            total_count: BigInt(3),
            roll_no: '26BCS114',
            name: 'Swasti Sharma',
            branch: 'Computer Science & Engineering',
            programme: 'B.Tech',
            latest_semester: 1,
            cgpa: 10,
            sgpa: 10,
          },
          {
            rank: BigInt(2),
            total_count: BigInt(3),
            roll_no: '26DEC028',
            name: 'Vinayak',
            branch: 'Electronics & Communication Engineering',
            programme: 'Dual Degree',
            latest_semester: 1,
            cgpa: 9.7,
            sgpa: 9.7,
          },
          {
            rank: BigInt(3),
            total_count: BigInt(3),
            roll_no: '26BAR001',
            name: 'Ananya',
            branch: 'Architecture',
            programme: 'B.Arch',
            latest_semester: 1,
            cgpa: 9.5,
            sgpa: 9.5,
          },
        ]);

        const ugYearRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=year&batch=26&programme=B.Tech`,
        );
        expect(ugYearRes.status).toBe(200);
        const ugYearBody = (await ugYearRes.json()) as {
          scope: string;
          batch: string;
          programme?: string;
          total: number;
          entries: Array<{ rank: number; rollNo: string; programme: string }>;
        };
        expect(ugYearBody.programme).toBe('B.Tech, Dual Degree & B.Arch');
        expect(ugYearBody.entries.map((e) => e.rollNo)).toEqual([
          '26BCS114',
          '26DEC028',
          '26BAR001',
        ]);
        const ugYearSql = (
          mockTx.$queryRaw.mock.calls[2]?.[0] as TemplateStringsArray | undefined
        )?.join(' ');
        expect(ugYearSql).not.toContain('AND branch =');
        expect(ugYearSql).toContain(
          "AND programme IN ('B.Tech', 'Dual Degree', 'B.Arch')",
        );

        mockTx.$queryRaw.mockResolvedValueOnce([
          {
            rank: BigInt(1),
            total_count: BigInt(2),
            roll_no: '26MCE002',
            name: 'Nasib',
            branch: 'Civil Engineering',
            programme: 'M.Tech',
            latest_semester: 1,
            cgpa: 9.64,
            sgpa: 9.64,
          },
          {
            rank: BigInt(2),
            total_count: BigInt(2),
            roll_no: '26MCS001',
            name: 'Aditya Singh',
            branch: 'Computer Science & Engineering',
            programme: 'M.Tech',
            latest_semester: 1,
            cgpa: 9.09,
            sgpa: 9.09,
          },
        ]);

        const mtechYearRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=year&batch=26&programme=M.Tech`,
        );
        expect(mtechYearRes.status).toBe(200);
        const mtechYearBody = (await mtechYearRes.json()) as {
          scope: string;
          batch: string;
          programme?: string;
          total: number;
          entries: Array<{ rank: number; rollNo: string; programme: string }>;
        };
        expect(mtechYearBody.scope).toBe('year');
        expect(mtechYearBody.batch).toBe('26');
        expect(mtechYearBody.programme).toBe('M.Tech');
        expect(mtechYearBody.total).toBe(2);
        expect(mtechYearBody.entries.map((e) => e.rollNo)).toEqual([
          '26MCE002',
          '26MCS001',
        ]);
        const mtechYearSql = (
          mockTx.$queryRaw.mock.calls[3]?.[0] as TemplateStringsArray | undefined
        )?.join(' ');
        expect(mtechYearSql).not.toContain('AND branch =');
        expect(mtechYearSql).toContain('AND programme =');

        // Missing branch/programme when scope=branch returns 400
        const badBranchRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=branch&batch=24`,
        );
        expect(badBranchRes.status).toBe(400);

        // Unsupported batch prefix returns empty list without querying DB
        const unsupportedRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=year&batch=17`,
        );
        expect(unsupportedRes.status).toBe(200);
        expect(await unsupportedRes.json()).toEqual({
          scope: 'year',
          batch: '17',
          total: 0,
          entries: [],
        });
        const unsupportedUgRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=year&batch=17&programme=Dual%20Degree`,
        );
        expect(unsupportedUgRes.status).toBe(200);
        expect(await unsupportedUgRes.json()).toEqual({
          scope: 'year',
          batch: '17',
          programme: 'B.Tech, Dual Degree & B.Arch',
          total: 0,
          entries: [],
        });
        const unsupportedProgRes = await fetch(
          `${baseUrl}/api/results/rankings?scope=year&batch=17&programme=M.Tech`,
        );
        expect(unsupportedProgRes.status).toBe(200);
        expect(await unsupportedProgRes.json()).toEqual({
          scope: 'year',
          batch: '17',
          programme: 'M.Tech',
          total: 0,
          entries: [],
        });
        expect(mockTx.$queryRaw).toHaveBeenCalledTimes(4);
      },
    );
  });

  it('defaults GET limit to 800 and decouples POST /cache limit to 60', async () => {
    await withServer(
      {
        RATE_LIMIT_MAX: undefined,
        CACHE_RATE_LIMIT_MAX: undefined,
        ADMIN_API_KEY: undefined,
        RESULT_API_KEY: undefined,
      },
      async (baseUrl) => {
        const getRes = await fetch(`${baseUrl}/api/results/24BCS001`);
        expect(getRes.status).toBe(200);
        expect(getRes.headers.get('ratelimit-limit')).toBe('800');

        const postRes = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{}',
        });
        expect(postRes.status).toBe(400);
        expect(postRes.headers.get('ratelimit-limit')).toBe('60');
      },
    );

    await withServer(
      {
        RATE_LIMIT_MAX: '10',
        CACHE_RATE_LIMIT_MAX: '2',
        ADMIN_API_KEY: undefined,
        RESULT_API_KEY: undefined,
      },
      async (baseUrl) => {
        const p1 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{}',
        });
        const p2 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{}',
        });
        const p3 = await fetch(`${baseUrl}/api/results/cache`, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: '{}',
        });
        expect(p1.status).toBe(400);
        expect(p2.status).toBe(400);
        expect(p3.status).toBe(429);

        // GET limiter remains independent and still allows requests.
        const getRes = await fetch(`${baseUrl}/api/results/24BCS001`);
        expect(getRes.status).toBe(200);
      },
    );
  });
});
