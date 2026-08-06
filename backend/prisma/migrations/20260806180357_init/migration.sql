-- CreateTable
CREATE TABLE "students" (
    "roll_no" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "branch" TEXT NOT NULL,
    "programme" TEXT NOT NULL,
    "batch" TEXT NOT NULL,
    "latest_semester" INTEGER NOT NULL,
    "cgpa" DOUBLE PRECISION NOT NULL,
    "sgpa" DOUBLE PRECISION NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "students_pkey" PRIMARY KEY ("roll_no")
);

-- CreateTable
CREATE TABLE "semester_results" (
    "id" SERIAL NOT NULL,
    "roll_no" TEXT NOT NULL,
    "semester" INTEGER NOT NULL,
    "sgpa" DOUBLE PRECISION NOT NULL,
    "cgpa" DOUBLE PRECISION NOT NULL,
    "created_at" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "semester_results_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "subjects" (
    "id" SERIAL NOT NULL,
    "semester_result_id" INTEGER NOT NULL,
    "subject_code" TEXT NOT NULL,
    "subject_name" TEXT NOT NULL,
    "credits" DOUBLE PRECISION NOT NULL,
    "grade" TEXT NOT NULL,
    "grade_points" DOUBLE PRECISION NOT NULL,

    CONSTRAINT "subjects_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "students_branch_idx" ON "students"("branch");

-- CreateIndex
CREATE INDEX "students_batch_idx" ON "students"("batch");

-- CreateIndex
CREATE INDEX "students_cgpa_idx" ON "students"("cgpa");

-- CreateIndex
CREATE INDEX "semester_results_roll_no_idx" ON "semester_results"("roll_no");

-- CreateIndex
CREATE UNIQUE INDEX "semester_results_roll_no_semester_key" ON "semester_results"("roll_no", "semester");

-- CreateIndex
CREATE INDEX "subjects_semester_result_id_idx" ON "subjects"("semester_result_id");

-- AddForeignKey
ALTER TABLE "semester_results" ADD CONSTRAINT "semester_results_roll_no_fkey" FOREIGN KEY ("roll_no") REFERENCES "students"("roll_no") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "subjects" ADD CONSTRAINT "subjects_semester_result_id_fkey" FOREIGN KEY ("semester_result_id") REFERENCES "semester_results"("id") ON DELETE CASCADE ON UPDATE CASCADE;
