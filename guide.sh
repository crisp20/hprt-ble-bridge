#!/bin/bash
guide() { cat <<'EOF'

======================================================================
  BEFORE YOU START
======================================================================

  HOW TO STOP THE INSTALLER
  --------------------------------------------------------------------
  If at any point you need to cancel the installation,
  use ctrl-c (hold control & press c) to exit the installer.
  You can close the terminal afterwards.

  HOW TO INTERACT WITH THE INSTALLER
  --------------------------------------------------------------------
  This installer will ask you a few questions.
  For each question:

    1. Type your answer (it appears after the question).
    2. Press the Enter key to submit it. Nothing happens until you press Enter.

    or...
    
    If you are not sure - just press Enter without typing anything.
    The installer then uses the suggested answer.

  HOW TO READ A QUESTION
  --------------------------------------------------------------------
  There are two kinds of questions:

    1) A question with one value in square brackets:

         Port [9100]:
               ^^^^
       9100 is the suggested answer.
       Press Enter to use it, or type a different value and then press Enter.

    2) A question with letters in square brackets, separated by / :

         Install another printer? [y/N]
                                   ^^^

         Choose your option - [y]es / [N]o
                              ^^^     ^^^ 

       These are the answers you can choose from: y = yes, n = no, etc.
       The CAPITAL letter (here N = no) is the suggested answer,
       and is the submitted answer if you just press Enter without typing anything.
       The answers are case-insensitive, both y or Y work.

  If a question asks for a duration, you can respond with an unit-suffixed whole number:
    e.g. 250ms   30s   15m
    ms = milliseconds   s = seconds   m = minutes   (other units are ignored)
    Unitless amount are assumed to be milliseconds (250 = 250ms).

  GOOD TO KNOW
  --------------------------------------------------------------------
  - Typed something wrong? Press Backspace to delete it before you submit.
    The arrow keys do not work here.

  - Text scrolls past while the installer works: that is normal.
    Wait until you see a question or the word "Done."

  - A window may ask for an ADMINISTRATOR name and password.
    If you don't have one, ask for IT assistance.

  - If the installer stops with a message, read it, then simply run the installer again.
    Re-running it is safe.

======================================================================

EOF
}

if [ -z "${HPRT_GUIDE_SHOWN:-}" ]; then
  guide
  export HPRT_GUIDE_SHOWN=1
fi