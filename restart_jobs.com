$ if "''p1'" .eqs. "COMPILE" then goto compile
$!
$ open/write test_restart_jobs sys$login:test_restart_jobs.com
$ write test_restart_jobs "$ show time"
$ write test_restart_jobs "$ show symbol/local p%"
$ close test_restart_jobs
$ initialize /queue stopped_batch_queue/batch
$ ! no need to start the queue, so you can see the entries created
$!
$ mcr sys$login:restart_jobs sys$Login:restart_jobs.example
$!
$ write sys$output "Create a new copy of the .COM and purge away the old one"
$ write sys$output "When RESTART_JOBS.EXAMPLE is processed only one entry"
$ write sys$output "has the RESTART_INVALID: flag so that one will be restarted"
$ write sys$output "the other jobs will be reported to the screen and an message"
$ write sys$output "will be sent to the accounting file."
$!
$ copy sys$login:test_restart_jobs.com sys$login:test_restart_jobs.com /log
$ purge sys$login:test_restart_jobs.com
$!
$ mcr sys$login:restart_jobs sys$Login:restart_jobs.example
$!
$ write sys$output "If you have the USER_ACCOUNTING utility avaiable you"
$ write sys$output "can use the command user/sinc=-00:10 /sear=restart_jobs"
$ write sys$output "to view the accounting entries."
$!
$ exit
$compile:
$ fortran/list restart_jobs
$ link/notrace/map restart_jobs
$ mcr []restart_jobs
$ exit
