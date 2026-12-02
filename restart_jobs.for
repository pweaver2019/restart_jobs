C
C	This program reads in a list of batch jobs from the file passed on the command line, the default
C	file is SYS$LOGIN:RESTART_JOBS.DAT. Each job is defined by a series of item codes starting with
C	the JOB_NAME item code. For details of the item codes look at the documentation for the system
C	service SYS$SNDJBC.
C
C	After reading in the list of batch jobs we walk through each batch job in the queues. For each job
C	we validate that the FID points to a valid file. If the file pointed to by the FID is no longer
C	valid then we check if the job is currently holding. If it is and if we have the job in our list
C	of jobs AND there is an entry in the job description setting for "RESTART_INVALID:" then we delete
C	the job and restart it with the new .COM file. If the FID is no longer valid and we do not have
C	a "RESTART_INVALID:" entry in the job description then the job is not restarted. Since the job
C	is not restarted the job will report;
C		Error opening primary input file SYS$INPUT
C		File not found
C	when it tries to run.
C
C	If the job_name is found in the queue and is in a PENDING, or EXECUTING state then nothing
C	is done. If the job_name is not in any queue or it is in the queue in a RETAINED status then
C	we will resubmit the job based on the parameters in the file we are processing.
C
C	The AFTER_TIME item code can contain a standard VMS Absolute date, TODAY, TOMORROW.
C	It can also contain LAST or FIRST for the Last Calendar and First Calendar day of the month, It can
C	contain a day of the week or day of the month. For example 3FRIDAY+3:30:00.00 will cause the job to
C	be submitted for the 3rd Friday of the month at 3:30 AM. See the sample RESTART_JOBS.EXAMPLE for
C	details and examples.
C
C	If any jobs are submitted then the LOCAL symbol $ENTRY will contain the entry number of the LAST
C	job submitted.
C
C	Peter Weaver, Weaver Consulting Services Inc.
C	peter@weaverconsulting.ca
C	V1.3
C

	options/extend_source

	implicit none

	include		'($SYSSRVNAM)'
	include		'(lib$routines)'
	include		'(str$routines)'
	include		'($STRDEF)'
	include		'($SSDEF)'
	include		'($sjcdef)/list'
	include		'($jbcmsgdef)/list'
	include		'($FIDDEF)/list'
	include		'($quidef)/list'
	include		'($lckdef)'
	include		'($libclidef)'

	parameter	max_items=85	! Maximum number of items defined, modify this if new items are added in future VMS releases
	parameter	max_entries=50	! Maximum number of queue entries that will be in RESTART_JOBS.DAT, modify this if your
					! system has more batch jobs that are defined in your RESTART_JOBS.DAT
	parameter	max_codes=50	! Maximum number of codes that can be defined for each entry, modify this is you have a
					! batch job defined with more codes.
	parameter	max_code_len=25	! Maximum length of the codes used in the file, VMS 8.4 does not have any codes > 25

	integer		i,j,k

	integer		dvi_len, w_fid

	integer		tmpcount
	character*30	tmpchar

	integer*4	status,status_q,status_j,status_f
	integer*4	noaccess,retained,executing
	character*255	infile
	integer*4	infilelength

	character*255	inline
	integer*4	inlinelength
	integer*4	iostat

	character*255	msgtxt,after_text

	character*255	filename_from_fid,file_specification
C
C	The array PARAM_NAME will contain all the parameter names read in from the input file
C
	character*(max_code_len)	param_name(max_entries,max_codes)
C
C	The array PARAM_VAL will contain all the paramter values read in from the input file
C
	character*255	param_val(max_entries,max_codes)
C
C	Keep track of whether we want to restart invalid files or not
C
	logical		restart_invalid(max_entries)
C
C	The array PARAM_LEN will contain the length of each item in PARAM_VAL
C
	integer*2	param_len(max_entries,max_codes)
	integer*4	entries_read

C
C	The HAVE_ENTRY tells us if we have a PENDING/EXECUTING/HOLDING entry for the jobs defined in the input file
C
	logical		have_entry(max_entries)
	logical		have_valid_code

	integer*4	position, position2
	character*(max_code_len)	entry_tmp
	character*255	code_tmp
	integer*4	codenum

	integer*4	timebuff(2)

	integer*4	entry_number
	integer*2	have_output

	logical		did_restart
	logical		invalid_file

	character*7	entry_number_str

C       Declare variables used in $GETQUIW item lists

	character*31	search_name
	character*31	queue_name
	character*39	job_name
	character*12	username
	character*28	file_identification
	integer*4	search_name_len,
	1		queue_name_len,
	2		job_name_len,
	3		username_len,
	4		msgtxt_len,
	5		entry_number_len,
	6		after_text_len
	integer*4	search_flags,
	1		job_status


C
C	The items are the items that we can possible set, right now we assume
C	that we are only allowing the SJC$_ENTER_FILE function code so we only
C	have items that are allowed for that function.
C
	character*(max_code_len)	item_code(MAX_ITEMS)
	character*1	item_type(MAX_ITEMS)	! B=Boolean, I=Input, O=Output, T=Time
	integer*4	item_value(MAX_ITEMS)

	structure /item_code_struc/
		union
			map
				integer*2	buf_length
				integer*2	item_code
				integer*4	buf_addr
				integer*4	ret_l_addr
			end map
			map
				integer*4	end_list
			end map
		end union
	end structure

C	Define I/O Status Block Structure

	structure	/iosblk/
		integer*4	sts
		integer*4	zeroed
	end structure

	structure / lckblk /
		integer*2	lock_status
		integer*2	null
		integer*4	lock_id
	end structure
	record / lckblk / lockstatus


	record /item_code_struc/ submit_list(max_codes)

C	Declare $GETQUIW item lists and I/O Status Block

	record /item_code_struc/ queue_list(4)
	record /item_code_struc/ job_list(6)
	record /item_code_struc/ file_list(3)
	record /iosblk/	iosb

	record /FIDDEF/fid

	character*2	ctmp1,ctmp2,ctmp3,ctmp4
	character*4	ctmp5
	integer*2	itmp1,itmp2,itmp3,itmp4
	integer*4	itmp5
	equivalence	(ctmp1,itmp1)
	equivalence	(ctmp2,itmp2)
	equivalence	(ctmp3,itmp3)
	equivalence	(ctmp4,itmp4)
	equivalence	(ctmp5,itmp5)

	integer*4	index



C
C	Create a lock here and/or wait for it to be free so we don't have two or more
C	processes trying to restart jobs at the same time.
C

	type *, 'Getting lock to avoid duplicate runs...'
	status = sys$enqw (, %val(lck$k_exmode),lockstatus,,
	1	'RESTART_JOBS_LOCK',,,,,,)
	if (.not. status) call lib$stop(%val(status))
	if (.not. lockstatus.lock_status) call lib$stop(%val(lockstatus.lock_status))
C
C	Setup all of the possible item codes and if they are Booleen, Input, Output or Time
C
	item_code(1) = 'SJC$_FILE_IDENTIFICATION'
	item_type(1) = 'I'
	item_value(1) = SJC$_FILE_IDENTIFICATION
	item_code(2) = 'SJC$_FILE_SPECIFICATION'
	item_type(2) = 'I'
	item_value(2) = SJC$_FILE_SPECIFICATION
	item_code(3) = 'SJC$_ACCOUNT_NAME'
	item_type(3) = 'I'
	item_value(3) = SJC$_ACCOUNT_NAME
	item_code(4) = 'SJC$_AFTER_TIME'
	item_type(4) = 'T'
	item_value(4) = SJC$_AFTER_TIME
	item_code(5) = 'SJC$_NO_AFTER_TIME'
	item_type(5) = 'B'
	item_value(5) = SJC$_NO_AFTER_TIME
	item_code(6) = 'SJC$_CHARACTERISTIC_NAME'
	item_type(6) = 'I'
	item_value(6) = SJC$_CHARACTERISTIC_NAME
	item_code(7) = 'SJC$_NO_CHARACTERISTICS'
	item_type(7) = 'B'
	item_value(7) = SJC$_NO_CHARACTERISTICS
	item_code(8) = 'SJC$_CHARACTERISTIC_NUMBER'
	item_type(8) = 'I'
	item_value(8) = SJC$_CHARACTERISTIC_NUMBER
	item_code(9) = 'SJC$_CLI'
	item_type(9) = 'I'
	item_value(9) = SJC$_CLI
	item_code(10) = 'SJC$_NO_CLI'
	item_type(10) = 'B'
	item_value(10) = SJC$_NO_CLI
	item_code(11) = 'SJC$_CPU_LIMIT'
	item_type(11) = 'I'
	item_value(11) = SJC$_CPU_LIMIT
	item_code(12) = 'SJC$_NO_CPU_LIMIT'
	item_type(12) = 'B'
	item_value(12) = SJC$_NO_CPU_LIMIT
	item_code(13) = 'SJC$_DELETE_FILE'
	item_type(13) = 'B'
	item_value(13) = SJC$_DELETE_FILE
	item_code(14) = 'SJC$_NO_DELETE_FILE'
	item_type(14) = 'B'
	item_value(14) = SJC$_NO_DELETE_FILE
	item_code(15) = 'SJC$_DOUBLE_SPACE'
	item_type(15) = 'B'
	item_value(15) = SJC$_DOUBLE_SPACE
	item_code(16) = 'SJC$_NO_DOUBLE_SPACE'
	item_type(16) = 'B'
	item_value(16) = SJC$_NO_DOUBLE_SPACE
	item_code(17) = 'SJC$_FILE_BURST'
	item_type(17) = 'B'
	item_value(17) = SJC$_FILE_BURST
	item_code(18) = 'SJC$_NO_FILE_BURST'
	item_type(18) = 'B'
	item_value(18) = SJC$_NO_FILE_BURST
	item_code(19) = 'SJC$_FILE_COPIES'
	item_type(19) = 'I'
	item_value(19) = SJC$_FILE_COPIES
	item_code(20) = 'SJC$_FILE_FLAG'
	item_type(20) = 'B'
	item_value(20) = SJC$_FILE_FLAG
	item_code(21) = 'SJC$_NO_FILE_FLAG'
	item_type(21) = 'I'
	item_value(21) = SJC$_NO_FILE_FLAG
	item_code(22) = 'SJC$_FILE_SETUP_MODULES'
	item_type(22) = 'I'
	item_value(22) = SJC$_FILE_SETUP_MODULES
	item_code(23) = 'SJC$_NO_FILE_SETUP_MODULES'
	item_type(23) = 'I'
	item_value(23) = SJC$_NO_FILE_SETUP_MODULES
	item_code(24) = 'SJC$_FILE_TRAILER'
	item_type(24) = 'B'
	item_value(24) = SJC$_FILE_TRAILER
	item_code(25) = 'SJC$_NO_FILE_TRAILER'
	item_type(25) = 'B'
	item_value(25) = SJC$_NO_FILE_TRAILER
	item_code(26) = 'SJC$_FIRST_PAGE'
	item_type(26) = 'B'
	item_value(26) = SJC$_FIRST_PAGE
	item_code(27) = 'SJC$_NO_FIRST_PAGE'
	item_type(27) = 'I'
	item_value(27) = SJC$_NO_FIRST_PAGE
	item_code(28) = 'SJC$_FORM_NAME'
	item_type(28) = 'B'
	item_value(28) = SJC$_FORM_NAME
	item_code(29) = 'SJC$_FORM_NUMBER'
	item_type(29) = 'I'
	item_value(29) = SJC$_FORM_NUMBER
	item_code(30) = 'SJC$_HOLD'
	item_type(30) = 'I'
	item_value(30) = SJC$_HOLD
	item_code(31) = 'SJC$_NO_HOLD'
	item_type(31) = 'B'
	item_value(31) = SJC$_NO_HOLD
	item_code(32) = 'SJC$_JOB_COPIES'
	item_type(32) = 'B'
	item_value(32) = SJC$_JOB_COPIES
	item_code(33) = 'SJC$_JOB_DEFAULT_RETAIN'
	item_type(33) = 'I'
	item_value(33) = SJC$_JOB_DEFAULT_RETAIN
	item_code(34) = 'SJC$_JOB_ERROR_RETAIN'
	item_type(34) = 'B'
	item_value(34) = SJC$_JOB_ERROR_RETAIN
	item_code(35) = 'SJC$_JOB_NAME'
	item_type(35) = 'I'
	item_value(35) = SJC$_JOB_NAME
	item_code(36) = 'SJC$_JOB_RETAIN'
	item_type(36) = 'I'
	item_value(36) = SJC$_JOB_RETAIN
	item_code(37) = 'SJC$_JOB_RETAIN_TIME'
	item_type(37) = 'B'
	item_value(37) = SJC$_JOB_RETAIN_TIME
	item_code(38) = 'SJC$_LAST_PAGE'
	item_type(38) = 'I'
	item_value(38) = SJC$_LAST_PAGE
	item_code(39) = 'SJC$_NO_LAST_PAGE'
	item_type(39) = 'I'
	item_value(39) = SJC$_NO_LAST_PAGE
	item_code(40) = 'SJC$_LOG_DELETE'
	item_type(40) = 'B'
	item_value(40) = SJC$_LOG_DELETE
	item_code(41) = 'SJC$_NO_LOG_DELETE'
	item_type(41) = 'B'
	item_value(41) = SJC$_NO_LOG_DELETE
	item_code(42) = 'SJC$_LOG_QUEUE'
	item_type(42) = 'B'
	item_value(42) = SJC$_LOG_QUEUE
	item_code(43) = 'SJC$_LOG_SPECIFICATION'
	item_type(43) = 'I'
	item_value(43) = SJC$_LOG_SPECIFICATION
	item_code(44) = 'SJC$_NO_LOG_SPECIFICATION'
	item_type(44) = 'I'
	item_value(44) = SJC$_NO_LOG_SPECIFICATION
	item_code(45) = 'SJC$_LOG_SPOOL'
	item_type(45) = 'B'
	item_value(45) = SJC$_LOG_SPOOL
	item_code(46) = 'SJC$_NO_LOG_SPOOL'
	item_type(46) = 'B'
	item_value(46) = SJC$_NO_LOG_SPOOL
	item_code(47) = 'SJC$_LOWERCASE'
	item_type(47) = 'B'
	item_value(47) = SJC$_LOWERCASE
	item_code(48) = 'SJC$_NO_LOWERCASE'
	item_type(48) = 'B'
	item_value(48) = SJC$_NO_LOWERCASE
	item_code(49) = 'SJC$_NOTE'
	item_type(49) = 'I'
	item_value(49) = SJC$_NOTE
	item_code(50) = 'SJC$_NO_NOTE'
	item_type(50) = 'B'
	item_value(50) = SJC$_NO_NOTE
	item_code(51) = 'SJC$_NOTIFY'
	item_type(51) = 'B'
	item_value(51) = SJC$_NOTIFY
	item_code(52) = 'SJC$_NO_NOTIFY'
	item_type(52) = 'B'
	item_value(52) = SJC$_NO_NOTIFY
	item_code(53) = 'SJC$_OPERATOR_REQUEST'
	item_type(53) = 'I'
	item_value(53) = SJC$_OPERATOR_REQUEST
	item_code(54) = 'SJC$_NO_OPERATOR_REQUEST'
	item_type(54) = 'I'
	item_value(54) = SJC$_NO_OPERATOR_REQUEST
	item_code(55) = 'SJC$_PAGE_HEADER'
	item_type(55) = 'B'
	item_value(55) = SJC$_PAGE_HEADER
	item_code(56) = 'SJC$_NO_PAGE_HEADER'
	item_type(56) = 'B'
	item_value(56) = SJC$_NO_PAGE_HEADER
	item_code(57) = 'SJC$_PAGINATE'
	item_type(57) = 'B'
	item_value(57) = SJC$_PAGINATE
	item_code(58) = 'SJC$_NO_PAGINATE'
	item_type(58) = 'B'
	item_value(58) = SJC$_NO_PAGINATE
	item_code(59) = 'SJC$_PARAMETER_1'
	item_type(59) = 'I'
	item_value(59) = SJC$_PARAMETER_1
	item_code(60) = 'SJC$_PARAMETER_2'
	item_type(60) = 'I'
	item_value(60) = SJC$_PARAMETER_2
	item_code(61) = 'SJC$_PARAMETER_3'
	item_type(61) = 'I'
	item_value(61) = SJC$_PARAMETER_3
	item_code(62) = 'SJC$_PARAMETER_4'
	item_type(62) = 'I'
	item_value(62) = SJC$_PARAMETER_4
	item_code(63) = 'SJC$_PARAMETER_5'
	item_type(63) = 'I'
	item_value(63) = SJC$_PARAMETER_5
	item_code(64) = 'SJC$_PARAMETER_6'
	item_type(64) = 'I'
	item_value(64) = SJC$_PARAMETER_6
	item_code(65) = 'SJC$_PARAMETER_7'
	item_type(65) = 'I'
	item_value(65) = SJC$_PARAMETER_7
	item_code(66) = 'SJC$_PARAMETER_8'
	item_type(66) = 'I'
	item_value(66) = SJC$_PARAMETER_8
	item_code(67) = 'SJC$_NO_PARAMETERS'
	item_type(67) = 'B'
	item_value(67) = SJC$_NO_PARAMETERS
	item_code(68) = 'SJC$_PASSALL'
	item_type(68) = 'B'
	item_value(68) = SJC$_PASSALL
	item_code(69) = 'SJC$_NO_PASSALL'
	item_type(69) = 'I'
	item_value(69) = SJC$_NO_PASSALL
	item_code(70) = 'SJC$_PRIORITY'
	item_type(70) = 'I'
	item_value(70) = SJC$_PRIORITY
	item_code(71) = 'SJC$_RAD'
	item_type(71) = 'I'
	item_value(71) = SJC$_RAD
	item_code(72) = 'SJC$_NO_RAD'
	item_type(72) = 'I'
	item_value(72) = SJC$_NO_RAD
	item_code(73) = 'SJC$_RESTART'
	item_type(73) = 'I'
	item_value(73) = SJC$_RESTART
	item_code(74) = 'SJC$_NO_RESTART'
	item_type(74) = 'B'
	item_value(74) = SJC$_NO_RESTART
	item_code(75) = 'SJC$_UIC'
	item_type(75) = 'I'
	item_value(75) = SJC$_UIC
	item_code(76) = 'SJC$_USERNAME'
	item_type(76) = 'I'
	item_value(76) = SJC$_USERNAME
	item_code(77) = 'SJC$_WSDEFAULT'
	item_type(77) = 'I'
	item_value(77) = SJC$_WSDEFAULT
	item_code(78) = 'SJC$_NO_WSDEFAULT'
	item_type(78) = 'B'
	item_value(78) = SJC$_NO_WSDEFAULT
	item_code(79) = 'SJC$_WSEXTENT'
	item_type(79) = 'I'
	item_value(79) = SJC$_WSEXTENT
	item_code(80) = 'SJC$_NO_WSEXTENT'
	item_type(80) = 'B'
	item_value(80) = SJC$_NO_WSEXTENT
	item_code(81) = 'SJC$_WSQUOTA'
	item_type(81) = 'I'
	item_value(81) = SJC$_WSQUOTA
	item_code(82) = 'SJC$_NO_WSQUOTA'
	item_type(82) = 'B'
	item_value(82) = SJC$_NO_WSQUOTA
	item_code(83) = 'SJC$_ENTRY_NUMBER_OUTPUT'
	item_type(83) = 'O'
	item_value(83) = SJC$_ENTRY_NUMBER_OUTPUT
	item_code(84) = 'SJC$_JOB_STATUS_OUTPUT'
	item_type(84) = 'O'
	item_value(84) = SJC$_JOB_STATUS_OUTPUT
	item_code(85) = 'SJC$_QUEUE'
	item_type(85) = 'I'
	item_value(85) = SJC$_QUEUE
C
C	Note that if you add any new items above then you must increase the parameter MAX_ITEMS
C
	do i = 1, max_entries
		do j = 1, max_codes
			param_name(i,j) = ' '
		end do
	end do

C
C	See if the user passed us a file spec in the command line by using something like;
C		MCR []RESTART_JOBS TESTFILE
C	Whatever is passed is parsed against SYS$LOGIN:RESTART_JOBS.DAT
C
	status = lib$get_foreign(infile,,infilelength,)
	open (unit=100,status='OLD',file=infile,defaultfile='SYS$LOGIN:RESTART_JOBS.DAT',READONLY)

	inquire(unit=100,name=INFILE)
	infilelength = lib$locc(' ',infile)
	type *, 'Processing: ',infile(1:infilelength)

C
C	Read in each line from our input file, ignore any lines that start with !
C
	iostat = 0
	entries_read = 0
	do while (iostat .eq. 0)
		read (100,'(Q,A)',iostat=iostat) inlinelength,inline
		if (inline(1:1) .ne. '!') then
			position = str$position(inline,':')
			entry_tmp = ' '
			status = str$pos_extr(entry_tmp,inline,1,position-1)
			if (.not. status) call lib$stop(%val(status))

			if (position .gt. max_code_len) then
				type *, 'The code in the line "', inline, '" is too long'
				call lib$stop(%val(4))
			endif

			code_tmp = ' '

C
C	This puts everything after the ":" into code_tmp
C
			status =  str$pos_extr(code_tmp,inline,position+1,inlinelength)
			if (.not. status) call lib$stop(%val(status))

C
C	Now we find the first non-whitespace in code_tmp
C
			position2 = str$find_first_not_in_set(code_tmp,char(32)//char(9)) ! space and tab

			status = str$upcase(entry_tmp,entry_tmp)

			if (entry_tmp .eq. 'JOB_NAME') then
				entries_read = entries_read + 1
				if (entries_read .gt. max_entries) then
					type *, 'You need to increase the parameter MAX_ENTRIES!'
					call lib$stop(%val(4))
				endif
				have_entry(entries_read) = .false.
				restart_invalid(entries_read) = .false.
				codenum = 0
			endif

			if (entry_tmp .eq. 'RESTART_INVALID') then
				restart_invalid(entries_read) = .true.
			else
				codenum = codenum + 1
				if (codenum .gt. max_codes) then
					type *, 'You need to increase the parameter MAX_CODES!'
					call lib$stop(%val(4))
				endif
				param_name(entries_read,codenum) = entry_tmp
				status = str$pos_extr(param_val(entries_read,codenum),code_tmp,position2,inlinelength-position)
				if (.not. status) call lib$stop(%val(status))

				param_len(entries_read,codenum) = inlinelength - position2 - position + 1
				if (param_len(entries_read,codenum) .eq. 0) param_len(entries_read,codenum) = 1


C 8  5 PARAMETER_1 "this will run on the 3rd day of the month"                54          56          2

D			type *, entries_read, codenum, param_name(entries_read,codenum)(1:position),
D	1			param_val(entries_read,codenum)(1:param_len(entries_read,codenum)),
D	2			param_len(entries_read,codenum), inlinelength, position2

			endif
		endif
	end do


	close(unit=100)

C
C	Now, walk though every queue entry, if we have a queue entry where the name matches one of the names in
C	the CODE array then mark the corresponding HAVE_ENTRY as .TRUE.
C

C
C	Declare variables used in $GETQUIW item lists
C

	search_name = '*'
	search_name_len = 1

C
C	Initialize item list for the display queue operation
C

	queue_list(1).buf_length = search_name_len
	queue_list(1).item_code = qui$_search_name
	queue_list(1).buf_addr = %loc(search_name)
	queue_list(1).ret_l_addr = 0
	queue_list(2).buf_length = 4
	queue_list(2).item_code = qui$_search_flags
	queue_list(2).buf_addr = %loc(search_flags)
	queue_list(2).ret_l_addr = 0
	queue_list(3).buf_length = 31
	queue_list(3).item_code = qui$_queue_name
	queue_list(3).buf_addr = %loc(queue_name)
	queue_list(3).ret_l_addr = %loc(queue_name_len)
	queue_list(4).end_list = 0

C
C	Initialize item list for the display job operation
C

	job_list(1).buf_length = 4
	job_list(1).item_code = qui$_search_flags
	job_list(1).buf_addr = %loc(search_flags)
	job_list(1).ret_l_addr = 0
	job_list(2).buf_length = 39
	job_list(2).item_code = qui$_job_name
	job_list(2).buf_addr = %loc(job_name)
	job_list(2).ret_l_addr = %loc(job_name_len)
	job_list(3).buf_length = 12
	job_list(3).item_code = qui$_username
	job_list(3).buf_addr = %loc(username)
	job_list(3).ret_l_addr = %loc(username_len)
	job_list(4).buf_length = 4
	job_list(4).item_code = qui$_job_status
	job_list(4).buf_addr = %loc(job_status)
	job_list(4).ret_l_addr = 0
	job_list(5).buf_length = 4
	job_list(5).item_code = qui$_entry_number
	job_list(5).buf_addr = %loc(entry_number)
	job_list(5).ret_l_addr = 0
	job_list(6).end_list = 0

C
C	Initialize the items for the Display File operation
C
	file_list(1).buf_length = 28
	file_list(1).item_code = qui$_file_identification
	file_list(1).buf_addr = %loc(file_identification)
	file_list(1).ret_l_addr = 0
	file_list(2).buf_length = 255
	file_list(2).item_code = qui$_file_specification
	file_list(2).buf_addr = %loc(file_specification)
	file_list(2).ret_l_addr = 0
	file_list(3).end_list = 0

	type *, 'Searching the queues for jobs...'

C
C	Request search of all jobs present in queues; also force
C	wildcard mode to maintain the internal search context block after
C	the first call when a non-wild queue name is entered -- this preserves
C	queue context for the subsequent display operation
C

	search_flags = (qui$m_search_wildcard .or.
	1		qui$m_search_all_jobs)

C
C	Dissolve any internal search contect block for the process
C

	status_q = sys$getquiw (,%val(qui$_cancel_operation),,,,,)

C
C	Locate next output queue; loop until an error status is returned
C

	do while (status_q)
		status_q = sys$getquiw (,
	1				%val(qui$_display_queue),,
	2				queue_list,
	3				iosb,,)
		if (status_q) status_q = iosb.sts
D		if (status_q) type *, 'Queue: ', queue_name(1:queue_name_len)

		status_j = 1

C
C	Get information on next job in queue; loop until error return
C

	do while (status_q .and. status_j)
		status_j = sys$getquiw (,
	1				%val(qui$_display_job),,
	2				job_list,
	3				iosb,,)
		if (status_j) status_j = iosb.sts
		noaccess = (job_status .and. qui$m_job_inaccessible)
		retained = (job_status .and. qui$m_job_retained)
		executing = (job_status .and. qui$m_job_executing)
		if (noaccess .ne. 0) then
			type *, 'No access, run this from a privleged account.'
		else
			if (status_j .ne. jbc$_nosuchjob .and. status_j .ne. jbc$_nomorejob) then
				if (retained .ne. 0) then
					type *, 'Retained Job #:' , entry_number, ' User: ',username(1:username_len),
	1					' Name: ',job_name(1:job_name_len)
				else
d					type *, 'Job: ',
d	1					username(1:username_len),' ',
d	2					job_name(1:job_name_len), status_j
					status_f = sys$getquiw (,
	1					%val(qui$_display_file),,
	2					file_list,
	3					iosb,,)

					dvi_len = zext(ichar(file_identification(1:1)))

C
C	ctmp* are character fields that have an equivalent itmp* field, so we
C	take characters out of the file_identification and move them into
C	the ctmp* fields, then use the itmp* fields to populate the fid
C	record.
C

					ctmp1 = file_identification(17:18)
					fid.fid$w_fid(1) = itmp1

					ctmp2 = file_identification(19:20)
					fid.fid$w_fid(2) = itmp2

					ctmp3 = file_identification(21:22)
					fid.fid$w_fid(3) = itmp3

				        status = lib$fid_to_name(file_identification(2:dvi_len+1),fid,filename_from_fid)
C
					index = LIB$MATCH_COND(status, SS$_NOSUCHFILE)

					if (index .gt. 0) then
						entry_number_len = log10(real(entry_number)) + 1
						write (entry_number_str,'(I<entry_number_len>)') entry_number
						msgtxt = '[RESTART_JOBS]***Entry:' // entry_number_str(1:entry_number_len) //
	1						 '- ' // job_name(1:job_name_len) // ' has an invalid file!!!'
						call str$trim(msgtxt,msgtxt,msgtxt_len)
						type *, msgtxt(1:msgtxt_len)
C
C	Add an entry in the accounting log so we have a recard that the job was restarted
C
						call send_accounting(msgtxt(1:msgtxt_len))

						call lib$signal(%val(status))
						invalid_file = .true.
					else
						if (.not. status) call lib$stop(%val(status))
						invalid_file = .false.
					endif

D					if (file_specification .ne. filename_from_fid) then
D						type *, file_specification, ' is not ', filename_from_fid
D					endif

D					type *, filename_from_fid

					do i = 1, entries_read
						if (job_name(1:job_name_len) .eq. param_val(i,1)) then
							have_entry(i) = .true.
							if (invalid_file .and. restart_invalid(i)) then
								submit_list(1).buf_length = queue_name_len
								submit_list(1).item_code = sjc$_queue
								submit_list(1).buf_addr = %loc(queue_name)
								submit_list(1).ret_l_addr = 0
								submit_list(2).buf_length = 4
								submit_list(2).item_code = sjc$_entry_number
								submit_list(2).buf_addr = %loc(entry_number)
								submit_list(2).ret_l_addr = 0
								submit_list(3).end_list = 0
								status = sys$sndjbcw (,%val(sjc$_delete_job),,submit_list,iosb,,)
								if (.not. status) call lib$signal(%val(status))
								entry_number_len = log10(real(entry_number)) + 1
								write (entry_number_str,'(I<entry_number_len>)') entry_number
								msgtxt = '[RESTART_JOBS] Deleted: ' //
	1								 job_name(1:job_name_len) // ' Entry# ' //
	1								entry_number_str(1:entry_number_len) //
	1								' for restart'
								call str$trim(msgtxt,msgtxt,msgtxt_len)
								type *, msgtxt(1:msgtxt_len)
C
C	Add an entry in the accounting log so we have a record that the job was restarted
C
								call send_accounting(msgtxt(1:msgtxt_len))

								have_entry(i) = .false.

							endif
						endif
					end do
				endif
			endif
		endif
	enddo
	enddo

	type *, 'Restarting jobs that are not in the queue...'
C
C	After walking through all the queue entries we walk through our HAVE_ENTRY array, if any are .FALSE. then
C	submit the job.
C
	did_restart = .false.
	do i = 1, entries_read			! i points to the entry that was read from the parameter file
		if (have_entry(i) .eq. .false.) then
			type *, 'We need to submit ', param_val(i,1)(1:param_len(i,1))
			after_text_len = 0
			did_restart = .true.
			have_output = 0
			do j = 1, max_codes	! j points to the PARAM_VAL() array
				if (param_name(i,j) .ne. ' ') then
					k = 0
					have_valid_code = .false.
					do while (.not. have_valid_code)
						k = k + 1
						if (k .gt. max_items) then
							type *, param_name(i,j) , ' is not a valid code'
							call lib$stop(%val(4))
						end if
						if (item_code(k) .eq. 'SJC$_' // param_name(i,j)) then
							have_valid_code = .true.

C
C	Assume that we have a 'B'oolean item and set buf_length to 0, if we actually have an 'I'nput, 'O'utput
C	or 'T'ime then overrite the buf_len.
C

							type *, '     ', item_code(k),' ',param_val(i,j)(1:param_len(i,j))

							submit_list(j).buf_length = 0
							if (item_type(k) .eq. 'I') submit_list(j).buf_length = param_len(i,j)
							if (item_type(k) .eq. 'O') submit_list(j).buf_length = 255	! assume that the output is 255 bytes.
							if (item_type(k) .eq. 'T') submit_list(j).buf_length = 8	! time takes 2 quadwords, or 8 bytes.
							submit_list(j).item_code = item_value(k)
							submit_list(j).buf_addr = 0
							if (item_type(k) .eq. 'I' .or. item_type(k) .eq. 'O')
	1		submit_list(j).buf_addr = %loc(param_val(i,j))
							if (item_type(k) .eq. 'T') then
								call convert_time(param_val(i,j),timebuff)
								submit_list(j).buf_addr = %loc(timebuff)
								if (item_code(k) .eq. 'SJC$_AFTER_TIME')
	1		call lib$format_date_time(after_text,timebuff,,after_text_len)
							endif
							submit_list(j).ret_l_addr = 0

D		type *, 'buf_length = ', submit_list(j).buf_length,' item_code= ',item_code(k)



						endif
					enddo
				else

C
C	If we have hit the end we add in the Output entry for the Entry Number
C
					if (have_output .eq. 0) then
						submit_list(j).buf_length = 4
						submit_list(j).item_code = sjc$_entry_number_output
						submit_list(j).buf_addr = %loc(entry_number)
						submit_list(j).ret_l_addr = 0
						have_output = 1

					else
						submit_list(J).end_list = 0
					endif
				endif
			enddo


D	do j=1,5
D		tmpchar = 'unknown'
D		do tmpcount =1, max_items
D			if (submit_list(j).item_code .eq. item_value(tmpcount)) tmpchar = item_code(tmpcount)
D		end do
D		type *, tmpchar, submit_list(j).buf_length,submit_list(j).item_code,submit_list(j).buf_addr,
D	1		submit_list(j).ret_l_addr
D	end do

			status = sys$sndjbcw(,
	1			%val(sjc$_enter_file),,
	1			submit_list,
	1			iosb,,)
			if (status) status = iosb.sts
			if (.not. status) then
				type *, 'Error while submiting ', param_val(i,1)(1:30)
				call lib$signal(%val(status))
			else
				entry_number_len = log10(real(entry_number)) + 1
				write (entry_number_str,'(I<entry_number_len>)') entry_number
				status = lib$set_symbol('$ENTRY',entry_number_str,LIB$K_CLI_LOCAL_SYM)
				if (.not. status) call lib$stop(%val(status))
				if (after_text_len .eq. 0) then
					after_text = 'Immediate'
					after_text_len = 9
				endif
				msgtxt = '[RESTART_JOBS] Submitted: ' // param_val(i,1)(1:param_len(i,1)) // ' Entry# ' //
	1				entry_number_str(1:entry_number_len) //
	1				' after: ' // after_text(1:after_text_len)
				call str$trim(msgtxt,msgtxt,msgtxt_len)
				type *, msgtxt(1:msgtxt_len)
C
C	Add an entry in the accounting log so we have a recard that the job was restarted
C
				call send_accounting(msgtxt(1:msgtxt_len))

			end if
		end if
	end do

	if (.not. did_restart) type *, 'No jobs to restart...'
	type *, 'Releasing the lock, done!'
	status = sys$deq (%val(lockstatus.lock_id),,,,)
	if (.not. status) call lib$signal(%val(status))

	end

C**************************************************************************************
C**************************************************************************************
C**************************************************************************************

	subroutine	convert_time(intime,outtime)

C
C	This subroutine converts a text date (intime) into a binary time (outtime), it accepts
C	any absolute date/time plus the standard TODAY, TOMORROW plus NOW, LAST, FIRST,
C	MONTHxx, [x]day_of_week. Any of the text fields can have a plus sign followed by a time.
C

	implicit	none

	include		'($libdtdef)'
	include		'(lib$routines)'
	include		'($LIBDEF)'

	character*(*)	intime
	integer*4	outtime(2)
	integer*4	status,index

	status = lib$convert_date_string(intime,outtime)
	index = lib$match_cond(status,LIB$_AMBDATTIM)
	if (index .gt. 0) then
C
		call text_to_date(intime,outtime)
	else
		if (.not. status) call lib$signal(%val(status))
	endif

	return
	end

C**************************************************************************************
C**************************************************************************************
C**************************************************************************************

	subroutine text_to_date(intime,outtime)

	implicit	none

	include		'($libdtdef)'
	include		'(lib$routines)'
	include		'($SYSSRVNAM)'
	include		'(str$routines)'

	character*(*)	intime
	integer*4	outtime(2),test_time(2),part1buf(2),part2buf(2)
	integer*4	status

	character*23	now_txt,tmp_time_txt
	character*255	part1,part2

	integer*2	part1num

	integer*4	DATE_CONTEXT

	integer*4	position

	integer*2	numtim(7)

	integer*4	test_time_dow,part1_dow
	integer*4	diff_day

	integer*4	i

	logical		have_vmsdate,
	1		have_month,
	1		have_dow,
	1		have_dow_num,
	1		have_now,
	1		have_first,
	1		have_last,
	1		have_nothing


C
C	Setup a comparison date format so we can compare dates
C

	status = lib$init_date_time_context (
     1		date_context,
     1		lib$k_output_format,
     1		'|!y4!mn0!d0!h04!m0!s0!c2|')
	if (.not. status) call lib$stop (%val(status))

C
C	Get the current time and format it in a comparison format
C
	status = sys$gettim(test_time)
	if (.not. status) call lib$stop (%val(status))

	status = lib$format_date_time (
     1		now_txt,
     1		test_time,
     1		date_context,
     1		,
     1		lib$m_date_fields)
	if (.not. status) call lib$stop (%val(status))
D	type *, 'test_time ',now_txt


C
C	Figure out what we have in the intime, split it into part1 and part 2 at the + if there is one
C
	position = str$position(intime,'+')
D	type *, 'position =', position
	if (position .ne. 0) then
		status = str$pos_extr(part1,intime,1,position-1)
		if (.not. status) call lib$signal(%val(status))
		status = str$pos_extr(part2,intime,position+1,255)
		if (.not. status) call lib$signal(%val(status))
D		type *, 'part1 = ', part1
D		type *, 'part2 = ', part2
	else
		part1 = intime
		part2 = ' '
	endif

	have_vmsdate = .true.		! Have TODAY or TOMORROW
	have_now = .false.		! Have NOW
	have_month = .false.		! Have MONTHxx
	have_first = .false.		! Have FIRST
	have_last = .false.		! Have LAST
	have_dow = .false.		! Have a Day Of the Week
	have_dow_num = .false.		! Have a specifc Day of the Week
	have_nothing = .true.		! Nothing was valid


C
C	If we have TODAY or TOMORROW in part1 then this will work, otherwise
C	we will get an ambiguous date-time error.
C
	status = lib$convert_date_string(part1,part1buf)
	if (status .eq. 1410116) then	! %LIB-F-AMBDATTIM, ambiguous date-time

		have_vmsdate = .false.
C
C	now we split part1 into the numeric part and the text part
C
		part1num = 0

		position = STR$FIND_FIRST_IN_SET(part1,'0123456789')
		select case (position)
			case (0)
				part1num = 0
				status = str$upcase(part1,part1)
				if (.not. status) call lib$signal(%val(status))
			case (1)
				read (part1(1:1),'(I1)') part1num
				status = str$upcase(part1,part1(2:255))
				if (.not. status) call lib$signal(%val(status))
			case (2:)
				read (part1(position:position+1),'(I2)') part1num
				status = str$upcase(part1,part1(1:position - 1))
				if (.not. status) call lib$signal(%val(status))
		end select

C
C	At this point, if we were passed 2SUNDAY+15:00:00.00 then we will have
C	part1num = 2, part1 = SUNDAY, part2 = 15:00:00.00. Now we use those fields
C	to set a bunch of flags.
C

		select case (part1)
			case ('NOW')
				have_now = .true.
				have_nothing = .false.
			case ('MONTH')
				have_month = .true.
				have_nothing = .false.
			case ('FIRST')
				have_first = .true.
				have_nothing = .false.
			case ('LAST')
				have_last = .true.
				have_nothing = .false.
			case ('MONDAY', 'TUESDAY', 'WEDNESDAY','THURSDAY','FRIDAY','SATURDAY','SUNDAY')
				have_nothing = .false.
				if (part1num .eq. 0) then
					have_dow = .true.
				else
					have_dow_num = .true.
				endif
		end select

		if (have_nothing) stop 'we have no valid part1!'
	endif

	tmp_time_txt = ' '

	do while (tmp_time_txt .lt. now_txt)

C
C	Process the PART1 string.
C

C
C	We we have TEST_TIME+hh:mmm:ss.cc then we convert PART2 (the hh:mmm:ss.cc text) into a relative time
C	then add that relative time to the NOW time that we created a few instructions ago.
C
	if (have_now) then
		STATUS = SYS$BINTIM(part2,part2buf)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		STATUS = lib$add_times(test_time,part2buf,outtime)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		part2 = ' '
	endif


	if (have_month) then
		STATUS = SYS$numtim(numtim,test_time)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		numtim(3) = part1num
		status = lib$convert_date_string(' ',part1buf,,127,numtim)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

	endif

	if (have_first) then
		STATUS = SYS$numtim(numtim,test_time)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		numtim(3) = 1
		status = lib$convert_date_string(' ',part1buf,,127,numtim)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))
	endif
	if (have_last) then
C
C	Get the first of the next month and then subtract 1 day (maybe, think about first+23:59?????)
C
		STATUS = SYS$numtim(numtim,test_time)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		numtim(3) = 1
		status = lib$convert_date_string(' ',test_time,,127,numtim)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		status = lib$cvt_to_internal_time(lib$k_delta_days,1,part1buf)
		if (.not. status) call lib$signal(%val(status))

		STATUS = lib$sub_times(test_time,part1buf,outtime)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		part1buf(1) = outtime(1)
		part1buf(2) = outtime(2)


	endif

	if (have_dow .or. have_dow_num) then
		select case (part1)
			case ('MONDAY')
				part1_dow = 1
			case ('TUESDAY')
				part1_dow = 2
			case ('WEDNESDAY')
				part1_dow = 3
			case ('THURSDAY')
				part1_dow = 4
			case ('FRIDAY')
				part1_dow = 5
			case ('SATURDAY')
				part1_dow = 6
			case ('SUNDAY')
				part1_dow = 7
		end select
	endif


	if (have_dow) then
		status = LIB$DAY_OF_WEEK(test_time,test_time_dow)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))


		diff_day = part1_dow - test_time_dow
		if (diff_day .lt. 0) then
			diff_day = diff_day + 7
		endif
		if (diff_day .eq. 0) then
			part1buf(1) = test_time(1)
			part1buf(2) = test_time(2)
		else

			status = lib$cvt_to_internal_time(lib$k_delta_days,diff_day,part1buf)
			if (.not. status) call lib$signal(%val(status))

			STATUS = lib$add_times(test_time,part1buf,outtime)
			IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

			part1buf(1) = outtime(1)
			part1buf(2) = outtime(2)
		endif

	endif

	if (have_dow_num) then
		STATUS = SYS$numtim(numtim,test_time)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		numtim(3) = 1
		status = lib$convert_date_string(' ',test_time,,127,numtim)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		status = LIB$DAY_OF_WEEK(test_time,test_time_dow)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))

		diff_day = part1_dow - test_time_dow
		if (diff_day .le. 0) then
			diff_day = diff_day + 7
		endif

		numtim(3) = (part1num - 1) * 7 + diff_day + 1
		status = lib$convert_date_string(' ',part1buf,,127,numtim)
		IF (.NOT. STATUS) CALL LIB$STOP(%VAL(STATUS))
	endif

C
C	At this point we have the date that part1 represented in the binary field part1buf, unless the
C	part1 was NOW, then we have the final time in outtime already and we blanked out PART2.
C

C
C	Add in the PART2 to the date we got from PART1
C

	if (part2 .ne. ' ') then
C
C	This will convert the text 03:30:00.00 from part2 into a delta time in part2buf
C
		status = lib$convert_date_string(part2,part2buf,,127)	! 127 allow all fields to be defaulted
		if (.not. status) call lib$signal(%val(status))

C
C	Convert the Part 2 into the 7 elements, ie. the 3:30 delta time in part2buf will become yyyy, mm, dd, 3, 3, 0, 0
C	in the 7 item array numtim
C

		status = sys$numtim(numtim,part2buf)
		if (.not. status) call lib$signal(%val(status))
C
C	Convert Part 1 into a date, this converts the binary part1buf into the text part1
C
		status = sys$asctim(,part1,part1buf)
		if (.not. status) call lib$signal(%val(status))

D	type *, 'converting ', part1(1:12)

C
C	This converts the 12 bytes from part 1 (dd-mmm-yyyy ) and the time from the 7 item numtim into
C	the binary time outtime, the 120 tells the routine to use the time from numtim as the defaults
C
		status = lib$convert_date_string(part1(1:12),outtime,,120,numtim)
		if (.not. status) call lib$signal(%val(status))

	else
C
C	If we did not have a part2 then just convert the text in part1 to outime.
C

		if (.not. have_now) status = lib$convert_date_string(part1,outtime)
		if (.not. status) call lib$signal(%val(status))
	endif



	status = lib$format_date_time (
     1		tmp_time_txt,
     1		outtime,
     1		date_context,
     1		,
     1		lib$m_date_fields)
	if (.not. status) call lib$stop (%val(status))

D	type *, 'outtime ',tmp_time_txt

	if (tmp_time_txt .lt. now_txt) then
D		type *, 'The start time has already passed!'
		if (have_vmsdate) then
C
C	If the time has already passed and we had a VMS date then add 24 hours to our time
C	and try again.
C
			outtime(1) = part1buf(1)
			outtime(2) = part1buf(2)

			status = lib$cvt_to_internal_time(lib$k_delta_days,1,part1buf)
			if (.not. status) call lib$signal(%val(status))

			status = lib$add_times(outtime,part1buf,part1buf)
			if (.not. status) call lib$stop(%val(status))


		else if (have_dow) then
C
C	If the time has already passed and we are looking for a DOW then add 7 days to our
C	now time and try again.
C
			status = lib$cvt_to_internal_time(lib$k_delta_days,7,part1buf)
			if (.not. status) call lib$signal(%val(status))

			status = lib$add_times(outtime,part1buf,test_time)
			if (.not. status) call lib$stop(%val(status))
C
C	If the time has already passed and we are looking for anything else then we advance the test_time to the next month
C	and try again.
C
		else
			status = sys$numtim(numtim,test_time)
			if (.not. status) call lib$signal(%val(status))

			numtim(2) = numtim(2) + 1
			if (numtim(2) .gt. 12) then
				numtim(2) = 1
				numtim(1) = numtim(1) + 1
			endif
D			type *, 'added one month to the test_time'

			status = lib$convert_date_string(' ',test_time,,127,numtim)
			if (.not. status) call lib$stop (%val(status))
C
		endif

	endif

	end do

C	type *, 'Final outtime ',tmp_time_txt

	return
	end


C**************************************************************************************
C**************************************************************************************
C**************************************************************************************

	subroutine send_accounting(msgtxt)

	implicit	none

	include		'($SYSSRVNAM)'
	include		'($SSDEF)'
	include		'($sjcdef)/list'

	character*(*)	msgtxt

	integer*4	status

	structure /item_code_struc/
		union
			map
				integer*2	buf_length
				integer*2	item_code
				integer*4	buf_addr
				integer*4	ret_l_addr
			end map
			map
				integer*4	end_list
			end map
		end union
	end structure

	structure	/iosblk/
		integer*4	sts
		integer*4	zeroed
	end structure


	record /item_code_struc/ accounting_list(2)
	record /iosblk/	iosb


	accounting_list(1).item_code = sjc$_accounting_message
	accounting_list(1).buf_length = len(msgtxt)
	accounting_list(1).buf_addr = %loc(msgtxt)
	accounting_list(1).ret_l_addr = 0
	accounting_list(2).item_code = 0
	status = sys$sndjbcw(,
	1	%VAL(SJC$_WRITE_ACCOUNTING),,
	1	accounting_list,
	1	iosb,,)
	if (status) status = iosb.sts
	if (.not. status) then
		type *, 'Error while sending to accounting'
		call lib$signal(%val(status))
	endif

	return

	end
