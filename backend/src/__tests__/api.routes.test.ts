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
}

const studentStore = new Map<string, MockStudent>();

const mockTx = {
  $connect: jest.fn().mockResolvedValue(undefined),
  $disconnect: jest.fn().mockResolvedValue(undefined),
  student: {
    findUnique: jest.fn(async ({ where }: { where: { rollNo: string } }) => {
      return studentStore.get(where.rollNo) ?? null;
    }),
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
  $queryRaw: jest.fn(async () => []),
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
  for (const [k, v] of Object.entries(envOverrides)) {
    if (v === undefined) delete process.env[k];
    else process.env[k] = v;
  }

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
});
