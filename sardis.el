;;; sardis.el --- sardis command runner integration -*- lexical-binding: t -*-

;; Author: sam kleinman
;; Maintainer: tychoish

;;; Commentary:

;; Integration with the sardis command runner/orchestrator.

;;; Code:

(require 'subr-x)

(declare-function alert "alert" (message &rest args))
(declare-function alert-define-style "alert" (name &rest plist))
(declare-function annotated-completing-read "annotated-completing-read"
                  (table &rest args))
(declare-function arch-daemons-register-service "arch-daemons-config"
                  (name &rest props))
(declare-function compilation-insert-annotation "compile" (&rest args))

;;; Alert style

(defun sardis-register-alert-style ()
  "Register `sardis' alert style with `alert'."
  (interactive)
  (when (fboundp 'alert-define-style)
    (alert-define-style
     'sardis
     :title "Notify via sardis"
     :notifier
     (lambda (info)
       (start-process
        "sardis-alert" nil
        "sardis" "notify" "send"
        (or (plist-get info :title) "emacs")
        (or (plist-get info :message) ""))))))

(when (featurep 'alert)
  (sardis-register-alert-style))

;;; Commands
(defun sardis--select-cmd ()
  "Select a sardis command using `annotated-completing-read'."
  (annotated-completing-read
   (thread-last (process-lines "sardis" "cmd" "--annotate")
                (mapcar (lambda (it) (split-string it "\t" t "[ \s\t\n]")))
                (mapcar (lambda (cc) (cons (car cc) (cadr cc)))))
   :prompt "sards.cmds =>"
   :require-match nil
   :category 'tychoish/sardis-cmds))

;;;###autoload
(defun sardis-run (&optional sardis-command)
  "Select and run a sardis command in a compile buffer.
When SARDIS-COMMAND is non-nil, run it without prompting."
  (interactive)
  (let* ((selection (or sardis-command
                        (sardis--select-cmd)))
         (task-id (format "sardis-cmd-%s" selection))
         (op-buffer-name (concat "*" task-id "*")))

    (with-current-buffer (get-buffer-create op-buffer-name)
      (letrec ((on-finish
                (lambda (compilation-buffer message)
                  (when (buffer-live-p compilation-buffer)
                    (with-current-buffer compilation-buffer
                      (remove-hook 'compilation-finish-functions on-finish t)))
                  (when-let* ((idle (current-idle-time)))
                    (when (and (< 30 (float-time idle))
                               (fboundp 'alert))
                      (alert (string-trim message)
                             :title (format "sardis: %s" selection)
                             :style 'sardis
                             :severity 'moderate
                             :category 'sardis))))))
        (add-hook 'compilation-finish-functions on-finish nil t))

      (save-excursion
        (goto-char (point-min))
        (let ((inhibit-read-only t))
          (if (zerop (buffer-size))
              (compilation-insert-annotation (format "# %s\n\n" selection))
            (compilation-insert-annotation "\n"))
          (compilation-insert-annotation
           (format "--- [%s] -- %s --\n"
                   selection
                   (format-time-string "%Y-%m-%d %H:%M:%S")))))

      (compilation-start
       (concat "sardis cmd " selection)
       nil
       (lambda (&optional _) op-buffer-name)
       nil
       nil))))

;;; Daemons Dashboard Integration

(defcustom sardis-daemons-config-file "~/garen/configs/sardis.system-config.yaml"
  "Path to the Sardis declarative system configuration file."
  :type 'file
  :group 'sardis)

;;;###autoload
(defun sardis-load-daemons-config (&optional file)
  "Load expected system service declarations from Sardis YAML FILE.
Defaults to `sardis-daemons-config-file'.  Registers parsed service
units into `arch-daemons-config-registry' when `arch-daemons-config'
is available."
  (interactive)
  (let ((path (expand-file-name (or file sardis-daemons-config-file))))
    (when (and (file-exists-p path) (featurep 'arch-daemons-config))
      (let* ((content (with-temp-buffer
                        (insert-file-contents path)
                        (buffer-string)))
             (parsed (when (fboundp 'yaml-parse-string)
                       (ignore-errors
                         (yaml-parse-string content
                                            :object-type 'plist
                                            :sequence-type 'list
                                            :object-key-type 'keyword))))
             (system (plist-get parsed :system))
             (systemd (plist-get system :systemd))
             (services (plist-get systemd :services)))
        (dolist (s services)
          (let* ((unit (or (plist-get s :unit) (plist-get s :name)))
                 (is-user (plist-get s :user))
                 (disabled (plist-get s :disabled))
                 (provider (if is-user 'systemd-user 'systemd-system))
                 (expected (if disabled 'inactive 'active)))
            (when unit
              (arch-daemons-register-service
               unit
               :name unit
               :provider provider
               :expected-status expected
               :doc (plist-get s :name)))))))))

(provide 'sardis)
;;; sardis.el ends here
