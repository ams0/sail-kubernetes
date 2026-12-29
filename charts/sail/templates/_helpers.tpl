{{- define "sail.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 40 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 40 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 40 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "sail.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: sail
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/* Sail sets the app.kubernetes.io labels of worker pods itself, so pods of a release are matched by these labels. */}}
{{- define "sail.driverLabels" -}}
sail-kubernetes/release: {{ include "sail.fullname" . }}
sail-kubernetes/role: driver
{{- end -}}

{{- define "sail.workerLabels" -}}
sail-kubernetes/release: {{ include "sail.fullname" . }}
sail-kubernetes/role: worker
{{- end -}}

{{- define "sail.serverSelector" -}}
app.kubernetes.io/name: sail
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/component: server
{{- end -}}

{{- define "sail.image" -}}
{{ .Values.image.repository }}:{{ required "image.tag is required" .Values.image.tag }}
{{- end -}}

{{- define "sail.driverServiceAccount" -}}
{{- if .Values.serviceAccount.driver.create -}}
{{ .Values.serviceAccount.driver.name | default (printf "%s-driver" (include "sail.fullname" .)) }}
{{- else -}}
{{ .Values.serviceAccount.driver.name | default "default" }}
{{- end -}}
{{- end -}}

{{- define "sail.workerServiceAccount" -}}
{{- if .Values.serviceAccount.worker.create -}}
{{ .Values.serviceAccount.worker.name | default (printf "%s-worker" (include "sail.fullname" .)) }}
{{- else -}}
{{ .Values.serviceAccount.worker.name | default "default" }}
{{- end -}}
{{- end -}}

{{- define "sail.driverPort" -}}50052{{- end -}}
{{- define "sail.workerPort" -}}50053{{- end -}}

{{/* Flattens nested configuration into SAIL_* variables. Input: dict "prefix" "values". */}}
{{- define "sail.configEnv" -}}
{{- $prefix := .prefix -}}
{{- range $key, $value := .values }}
{{- $name := printf "%s%s" $prefix (upper $key) }}
{{- if kindIs "map" $value }}
{{- include "sail.configEnv" (dict "prefix" (printf "%s__" $name) "values" $value) }}
{{- else if not (kindIs "invalid" $value) }}
{{- if kindIs "slice" $value }}
{{- fail (printf "config: write the list for %s as a string in Sail's syntax" $name) }}
{{- end }}
{{- if regexMatch "^SAIL_(MODE$|KUBERNETES__|INTERNAL|CLUSTER__(DRIVER_|SESSION_ID$|WORKER_ID$|WORKER_LISTEN_|WORKER_EXTERNAL_))" $name }}
{{- fail (printf "config: %s is managed by the chart" $name) }}
{{- end }}
{{- $text := toString $value }}
{{- if and (kindIs "float64" $value) (eq (floor $value) $value) }}
{{- $text = toString (int64 $value) }}
{{- end }}
- name: {{ $name }}
  value: {{ $text | quote }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Environment shared by the driver and the workers. */}}
{{- define "sail.commonEnv" -}}
{{- include "sail.configEnv" (dict "prefix" "SAIL_" "values" .Values.config) }}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Merged by Sail into the worker pods that it creates. */}}
{{- define "sail.workerPodTemplate" -}}
metadata:
  labels:
    {{- with .Values.worker.podLabels }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
    {{- include "sail.workerLabels" . | nindent 4 }}
  {{- with .Values.worker.podAnnotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  automountServiceAccountToken: false
  enableServiceLinks: false
  {{- with .Values.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  securityContext:
    {{- toYaml .Values.podSecurityContext | nindent 4 }}
  {{- with .Values.worker.nodeSelector }}
  nodeSelector:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.worker.tolerations }}
  tolerations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.worker.affinity }}
  affinity:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with .Values.worker.priorityClassName }}
  priorityClassName: {{ . }}
  {{- end }}
  containers:
    - name: worker
      ports:
        - name: worker
          containerPort: {{ include "sail.workerPort" . }}
      env:
        - name: SAIL_CLUSTER__WORKER_LISTEN_PORT
          value: {{ include "sail.workerPort" . | quote }}
        {{- include "sail.commonEnv" . | nindent 8 }}
      {{- with .Values.extraEnvFrom }}
      envFrom:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      resources:
        {{- toYaml .Values.worker.resources | nindent 8 }}
      securityContext:
        {{- toYaml .Values.securityContext | nindent 8 }}
      volumeMounts:
        {{- include "sail.volumeMounts" . | nindent 8 }}
  volumes:
    {{- include "sail.volumes" . | nindent 4 }}
{{- end -}}

{{- define "sail.volumeMounts" -}}
- name: tmp
  mountPath: /tmp
{{- with .Values.extraVolumeMounts }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "sail.volumes" -}}
- name: tmp
  emptyDir:
    sizeLimit: {{ .Values.tmpSizeLimit }}
{{- with .Values.extraVolumes }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Environment of a driver: the server or a batch job. */}}
{{- define "sail.driverEnv" -}}
- name: SAIL_MODE
  value: {{ .Values.mode }}
{{- if eq .Values.mode "kubernetes-cluster" }}
- name: SAIL_CLUSTER__DRIVER_LISTEN_HOST
  value: "0.0.0.0"
- name: SAIL_CLUSTER__DRIVER_LISTEN_PORT
  value: {{ include "sail.driverPort" . | quote }}
- name: SAIL_CLUSTER__DRIVER_EXTERNAL_HOST
  valueFrom:
    fieldRef:
      fieldPath: status.podIP
- name: SAIL_KUBERNETES__IMAGE
  value: {{ include "sail.image" . | quote }}
- name: SAIL_KUBERNETES__IMAGE_PULL_POLICY
  value: {{ .Values.image.pullPolicy }}
- name: SAIL_KUBERNETES__NAMESPACE
  valueFrom:
    fieldRef:
      fieldPath: metadata.namespace
- name: SAIL_KUBERNETES__DRIVER_POD_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
- name: SAIL_KUBERNETES__WORKER_POD_NAME_PREFIX
  value: {{ include "sail.fullname" . }}-worker-
- name: SAIL_KUBERNETES__WORKER_SERVICE_ACCOUNT_NAME
  value: {{ include "sail.workerServiceAccount" . }}
{{- /* Kubernetes expands $(VAR) in values, so escape it to keep it for the workers. */}}
- name: SAIL_KUBERNETES__WORKER_POD_TEMPLATE
  value: {{ include "sail.workerPodTemplate" . | fromYaml | toJson | replace "$(" "$$(" | quote }}
{{- end }}
{{- include "sail.commonEnv" . }}
{{- end -}}

{{/* Pod spec of a batch job. Input: dict "root" "job" "scriptConfigMap". */}}
{{- define "sail.jobSpec" -}}
{{- $root := .root -}}
{{- $job := .job -}}
backoffLimit: {{ $job.backoffLimit }}
{{- with $job.activeDeadlineSeconds }}
activeDeadlineSeconds: {{ int64 . }}
{{- end }}
template:
  metadata:
    labels:
      {{- include "sail.labels" $root | nindent 6 }}
      app.kubernetes.io/component: job
      {{- include "sail.driverLabels" $root | nindent 6 }}
  spec:
    restartPolicy: Never
    serviceAccountName: {{ include "sail.driverServiceAccount" $root }}
    automountServiceAccountToken: {{ eq $root.Values.mode "kubernetes-cluster" }}
    # Service links add SAIL_* variables, which Sail would read as configuration.
    enableServiceLinks: false
    # `sail spark run` does not react to SIGTERM.
    terminationGracePeriodSeconds: 5
    {{- with $root.Values.imagePullSecrets }}
    imagePullSecrets:
      {{- toYaml . | nindent 6 }}
    {{- end }}
    securityContext:
      {{- toYaml $root.Values.podSecurityContext | nindent 6 }}
    containers:
      - name: job
        image: {{ include "sail.image" $root | quote }}
        imagePullPolicy: {{ $root.Values.image.pullPolicy }}
        command: [sail]
        args: [spark, run, -f, {{ $job.file | default "/scripts/job.py" | quote }}]
        env:
          {{- include "sail.driverEnv" $root | nindent 10 }}
          {{- with $job.env }}
          {{- toYaml . | nindent 10 }}
          {{- end }}
        {{- with $root.Values.extraEnvFrom }}
        envFrom:
          {{- toYaml . | nindent 10 }}
        {{- end }}
        resources:
          {{- toYaml $job.resources | nindent 10 }}
        securityContext:
          {{- toYaml $root.Values.securityContext | nindent 10 }}
        volumeMounts:
          {{- include "sail.volumeMounts" $root | nindent 10 }}
          {{- if $job.script }}
          - name: script
            mountPath: /scripts
          {{- end }}
    volumes:
      {{- include "sail.volumes" $root | nindent 6 }}
      {{- if $job.script }}
      - name: script
        configMap:
          name: {{ .scriptConfigMap }}
      {{- end }}
{{- end -}}
