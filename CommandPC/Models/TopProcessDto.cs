using System;
using System.Collections.Generic;

namespace Command.Models
{
    /// <summary>
    /// Resumo de consumo de processo sanitizado (apenas PID, nome, RAM, CPU, horário de início e flag de proteção; sem caminhos ou parâmetros).
    /// </summary>
    public class TopProcessDto
    {
        public int Pid { get; set; }
        public string Name { get; set; } = string.Empty;
        public float MemoryMB { get; set; }
        public float? CpuPercent { get; set; }
        public DateTime? StartTimeUtc { get; set; }
        public bool IsProtected { get; set; }
    }

    /// <summary>
    /// Resposta de processos mais consumidores agrupados por memória e por CPU.
    /// </summary>
    public class TopProcessesResponseDto
    {
        public List<TopProcessDto> ByMemory { get; set; } = new();
        public List<TopProcessDto> ByCpu { get; set; } = new();
    }

    /// <summary>
    /// Requisição autenticada e confirmada para encerramento de um processo específico por PID.
    /// </summary>
    public class TerminateProcessRequest
    {
        public bool Confirmed { get; set; }
        public string? RequestId { get; set; }
        public string? DeviceId { get; set; }
        public string Mode { get; set; } = "graceful";
        public DateTime? ExpectedStartTimeUtc { get; set; }
    }

    public enum ProcessTerminationOutcome
    {
        Succeeded,
        ProtectedProcess,
        NotFound,
        PidReused,
        GracefulTimeout,
        AccessDenied,
        InvalidRequest,
        Failed
    }

    public class ProcessTerminationResult
    {
        public bool Success { get; set; }
        public ProcessTerminationOutcome Outcome { get; set; }
        public int Pid { get; set; }
        public string? ProcessName { get; set; }
        public string Mode { get; set; } = "graceful";
        public string? ErrorCode { get; set; }
        public string? ErrorMessage { get; set; }
    }
}
