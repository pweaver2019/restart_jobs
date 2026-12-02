# RESTART JOBS

Everybody has a process for restarting jobs in the batch queue, this is mine. It has three unique features that might make it worth a look.

## Description

This repository has a FORTRAN program that opens a file that was passed to it. The default mask for the filename is SYS$LOGIN:RESTART_JOBS.DAT. Each job to be restarted is defined in the file starting with "JOB_NAME:" then each line is read in looking for a value that can be passed to sys$sndjbc.

There are three features that make this restart jobs utility unique.

1. The AFTER_TIME: can be defined as a standard VMS date/time, or it can be

             TODAY - Today's date
             TOMORROW - Tomorrow's date (you probably do not want to use TOMORROW, use TODAY instead.)
             LAST - Last calendar day of the month
             FIRST - First calendar day of the month
             MONTHxx - Where xx is a two digit day, so MONTH15 will be on the next 15th of a month
             SUNDAY
             MONDAY
             TUESDAY
             WEDNESDAY
             THURSDAY
             FRIDAY
             SATURDAY
             xSUNDAY - the x'th Sunday of the month
             xMONDAY - the x'th Monday of the month
             xTUESDAY - the x'th Tuesday of the month
             xWEDNESDAY - the x'th Wednesday of the month
             xTHURSDAY - the x'th Thursday of the month
             xFRIDAY - the x'th Friday of the month
             xSATURDAY - the x'th Saturday of the month

2. In addition to all the parameters that can be sent to sys$sndjbc there is also a "RESTART_INVALID:" item. The queue manager stores both the filename and the FID of the file that is scheduled to run. When the job controller starts the job it finds the file using the FID. If the FID is no longer valid then the job fails with the error "Error opening primary input file SYS$INPUT" in the .LOG. Adding RESTART_INVALID: to the job specification causes the code to check if the FID is still valid and if the FID is not valid the queued job is deleted and a new job is submitted. This is very handy if the file for a queued job is edited and then purged away before the job starts.

3. It runs fast. Most sites use DCL to watch restart lost jobs. This runs as an executable. On my systems I run this every time a privileged user logs in interactively or in a batch.

## Usage

To build the program, copy the contents of this repository to a directory and use the command "@RESTART_JOBS COMPILE" to compile a new version.

There is an RESTART_JOBS.EXAMPLE file that shows various AFTER_TIME examples. If you "@RESTART_JOBS" the script will create a new batch queue named STOPPED_BATCH_QUEUE and submit the jobs to run in that new queue. It also creates a new script named sys$login:test_restart_jobs.com. The script assumes that RESTART_JOBS.EXAMPLE is in SYS$LOGIN. Modify the script to point to your directory if you want to have RESTART_JOBS.EXAMPLE in another location.

The basic syntax is

    $ RUN RESTART_JOBS    ! Will use SYS$LOGIN:RESTART_JOBS.DAT as the job definition file
    $ MCR []RESART_JOBS PRD_COM:PRODUCTION_JOBS ! Will use PRD_COM:PRODUCTION_JOBS.DAT

## Example

        $ @restart_jobs
        Getting lock to avoid duplicate runs...
        Processing: SYS$USERS:[TESTUSER]restart_jobs.example;10
        Searching the queues for jobs...
        Restarting jobs that are not in the queue...
        We need to submit monday_1300
            SJC$_JOB_NAME             monday_1300
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_LOG_DELETE
            SJC$_NO_LOG_SPOOL
            SJC$_USERNAME             system
            SJC$_PARAMETER_1          this is p1
            SJC$_PARAMETER_3          this is p3
            SJC$_AFTER_TIME           monday+13:00
            SJC$_NOTE
        This will run on Monday at 13:00, with P1, P2 will default to "" and P3.
        [RESTART_JOBS] Submitted: monday_1300 Entry# 684 after:  7-DEC-2026 13:00:00.00
        We need to submit last_2359
            SJC$_JOB_NAME             last_2359
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           last+23:59
            SJC$_NOTE
        This will run at 23:59 on the last day of the current month
        [RESTART_JOBS] Submitted: last_2359 Entry# 685 after: 31-DEC-2026 23:59:00.00
        We need to submit first_0600
            SJC$_JOB_NAME             first_0600
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           first+06:00
            SJC$_NO_LOG_SPOOL
            SJC$_NOTE
        This will run at 6:00 on the first day of the month, if submitted after 6:00 on
        the first then it will be next month, if we are past 6:00 on the first it will run next month
        [RESTART_JOBS] Submitted: first_0600 Entry# 686 after:  1-JAN-2027 06:00:00.00
        We need to submit 3rdsat0200
            SJC$_JOB_NAME             3rdsat0200
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           3saturday+02:00
            SJC$_NO_LOG_SPOOL
            SJC$_NOTE
        This will run at 2:00 on the 3rd Saturday, either this month or next depending on when the program was run.
        [RESTART_JOBS] Submitted: 3rdsat0200 Entry# 687 after: 19-DEC-2026 02:00:00.00
        We need to submit 2ndtues0300
            SJC$_JOB_NAME             2ndtues0300
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           2tuesday+03:00
            SJC$_NO_LOG_SPOOL
            SJC$_NOTE
        This will run at 3:00 on the 2nd Saturday, either this month or next depending on when the program was run.
        [RESTART_JOBS] Submitted: 2ndtues0300 Entry# 688 after: 15-DEC-2026 03:00:00.00
        We need to submit 1stmon0900
            SJC$_JOB_NAME             1stmon0900
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           1monday+09:00
            SJC$_PARAMETER_1          this will run on the 1st Monday of the month at 9AM
            SJC$_NO_LOG_SPOOL
            SJC$_NOTE
        This will run at 09:00 on the 1st Monday, either this month or next depending on when the program was run.
        [RESTART_JOBS] Submitted: 1stmon0900 Entry# 689 after:  7-DEC-2026 09:00:00.00
        We need to submit 15thmonth0900
            SJC$_JOB_NAME             15thmonth0900
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           month15+21:00
            SJC$_NO_LOG_SPOOL
        [RESTART_JOBS] Submitted: 15thmonth0900 Entry# 690 after: 15-DEC-2026 21:00:00.00
        We need to submit 03rdmonth0900
            SJC$_JOB_NAME             03rdmonth0900
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           month03+11:00
            SJC$_PARAMETER_1          this will run on the 3rd day of the month
            SJC$_NO_LOG_SPOOL
        [RESTART_JOBS] Submitted: 03rdmonth0900 Entry# 691 after:  3-DEC-2026 11:00:00.00
        We need to submit plus1hour
            SJC$_JOB_NAME             plus1hour
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           now+0 01:00:00.00
            SJC$_NO_LOG_SPOOL
            SJC$_LOG_DELETE
            SJC$_NOTE
        This will run one hour from now, it will not keep the log file
        [RESTART_JOBS] Submitted: plus1hour Entry# 692 after:  1-DEC-2026 19:56:46.09
        Releasing the lock, done!


        Create a new copy of the .COM and purge away the old one
        When RESTART_JOBS.EXAMPLE is processed only one entry
        has the RESTART_INVALID: flag so that one will be restarted
        the other jobs will be reported to the screen and an message
        will be sent to the accounting file.


        %COPY-S-COPIED, SYS$USERS:[TESTUSER]test_restart_jobs.com;1 copied to SYS$USERS:[TESTUSER]test_restart_jobs.com;2 (0.50KB)
        %PURGE-I-FILPURG, SYS$USERS:[TESTUSER]test_restart_jobs.com;1 deleted (4KB)
        Getting lock to avoid duplicate runs...
        Processing: SYS$USERS:[TESTUSER]restart_jobs.example;10
        Searching the queues for jobs...
        [RESTART_JOBS]***Entry:692- plus1hour has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:691- 03rdmonth0900 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS] Deleted: 03rdmonth0900 Entry# 691 for restart
        [RESTART_JOBS]***Entry:689- 1stmon0900 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:684- monday_1300 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:688- 2ndtues0300 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:690- 15thmonth0900 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:687- 3rdsat0200 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:685- last_2359 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        [RESTART_JOBS]***Entry:686- first_0600 has an invalid file!!!
        %SYSTEM-W-NOSUCHFILE, no such file
        Restarting jobs that are not in the queue...
        We need to submit 03rdmonth0900
            SJC$_JOB_NAME             03rdmonth0900
            SJC$_FILE_SPECIFICATION   sys$login:TEST_RESTART_JOBS.COM
            SJC$_QUEUE                STOPPED_BATCH_QUEUE
            SJC$_AFTER_TIME           month03+11:00
            SJC$_PARAMETER_1          this will run on the 3rd day of the month
            SJC$_NO_LOG_SPOOL
        [RESTART_JOBS] Submitted: 03rdmonth0900 Entry# 693 after:  3-DEC-2026 11:00:00.00
        Releasing the lock, done!
        If you have the USER_ACCOUNTING utility avaiable you
        can use the command user/sinc=-00:10 /sear=restart_jobs
        to view the accounting entries.


        $ user/sinc=-00:10 /sear=restart_jobs
        Date        Time        Username     Text
        ----------- ----------- ------------ ----
        1-DEC-2026 18:56:45.99 TESTUSER      [RESTART_JOBS] Submitted: monday_1300 Entry# 684 after:  7-DEC-2026 13:00:00.00
        1-DEC-2026 18:56:46.00 TESTUSER      [RESTART_JOBS] Submitted: last_2359 Entry# 685 after: 31-DEC-2026 23:59:00.00
        1-DEC-2026 18:56:46.01 TESTUSER      [RESTART_JOBS] Submitted: first_0600 Entry# 686 after:  1-JAN-2027 06:00:00.00
        1-DEC-2026 18:56:46.03 TESTUSER      [RESTART_JOBS] Submitted: 3rdsat0200 Entry# 687 after: 19-DEC-2026 02:00:00.00
        1-DEC-2026 18:56:46.04 TESTUSER      [RESTART_JOBS] Submitted: 2ndtues0300 Entry# 688 after: 15-DEC-2026 03:00:00.00
        1-DEC-2026 18:56:46.06 TESTUSER      [RESTART_JOBS] Submitted: 1stmon0900 Entry# 689 after:  7-DEC-2026 09:00:00.00
        1-DEC-2026 18:56:46.07 TESTUSER      [RESTART_JOBS] Submitted: 15thmonth0900 Entry# 690 after: 15-DEC-2026 21:00:00.00
        1-DEC-2026 18:56:46.08 TESTUSER      [RESTART_JOBS] Submitted: 03rdmonth0900 Entry# 691 after:  3-DEC-2026 11:00:00.00
        1-DEC-2026 18:56:46.09 TESTUSER      [RESTART_JOBS] Submitted: plus1hour Entry# 692 after:  1-DEC-2026 19:56:46.09
        1-DEC-2026 18:56:46.17 TESTUSER      [RESTART_JOBS]***Entry:692- plus1hour has an invalid file!!!
        1-DEC-2026 18:56:46.17 TESTUSER      [RESTART_JOBS]***Entry:691- 03rdmonth0900 has an invalid file!!!
        1-DEC-2026 18:56:46.18 TESTUSER      [RESTART_JOBS] Deleted: 03rdmonth0900 Entry# 691 for restart
        1-DEC-2026 18:56:46.18 TESTUSER      [RESTART_JOBS]***Entry:689- 1stmon0900 has an invalid file!!!
        1-DEC-2026 18:56:46.18 TESTUSER      [RESTART_JOBS]***Entry:684- monday_1300 has an invalid file!!!
        1-DEC-2026 18:56:46.19 TESTUSER      [RESTART_JOBS]***Entry:688- 2ndtues0300 has an invalid file!!!
        1-DEC-2026 18:56:46.19 TESTUSER      [RESTART_JOBS]***Entry:690- 15thmonth0900 has an invalid file!!!
        1-DEC-2026 18:56:46.20 TESTUSER      [RESTART_JOBS]***Entry:687- 3rdsat0200 has an invalid file!!!
        1-DEC-2026 18:56:46.20 TESTUSER      [RESTART_JOBS]***Entry:685- last_2359 has an invalid file!!!
        1-DEC-2026 18:56:46.21 TESTUSER      [RESTART_JOBS]***Entry:686- first_0600 has an invalid file!!!
        1-DEC-2026 18:56:46.23 TESTUSER      [RESTART_JOBS] Submitted: 03rdmonth0900 Entry# 693 after:  3-DEC-2026 11:00:00.00
