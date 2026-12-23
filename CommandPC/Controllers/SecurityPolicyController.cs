using System;
using System.Collections.Generic;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Route("api/security")]
    [Route("api/v1/security")]
    public class SecurityPolicyController : ControllerBase
    {
        private readonly ISecurityPolicyService _securityPolicy;

        public SecurityPolicyController(ISecurityPolicyService securityPolicy)
        {
            _securityPolicy = securityPolicy ?? throw new ArgumentNullException(nameof(securityPolicy));
        }

        [HttpGet("devices")]
        public ActionResult<IReadOnlyList<DevicePermissionDto>> GetDevices()
        {
            return Ok(_securityPolicy.GetDevicePermissions());
        }

        [HttpPost("devices/role")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult<DevicePermissionDto> SetDeviceRole([FromBody] UpdateDeviceRoleRequest request)
        {
            if (request == null)
            {
                return BadRequest("Payload cannot be null.");
            }

            try
            {
                var result = _securityPolicy.SetDeviceRole(request.DeviceId, request.Role);
                return Ok(result);
            }
            catch (ArgumentException ex)
            {
                return BadRequest(ex.Message);
            }
        }

        [HttpGet("audit")]
        public ActionResult<IReadOnlyList<SecurityAuditEntryDto>> GetAudit([FromQuery] int limit = 100)
        {
            return Ok(_securityPolicy.GetAuditLog(limit));
        }

        [HttpGet("scripts")]
        public ActionResult GetScriptsPolicy()
        {
            return Ok(new { enabled = _securityPolicy.ScriptsEnabled });
        }

        [HttpPost("scripts")]
        [Authorize(Policy = AuthPolicies.FullControl)]
        public ActionResult SetScriptsPolicy([FromBody] UpdateScriptsPolicyRequest? request)
        {
            if (request == null) return BadRequest("Payload cannot be null.");
            if (!ActionPolicy.IsLocal(HttpContext.Connection.RemoteIpAddress))
            {
                return StatusCode(403, new { error = "A permissão de scripts só pode ser alterada localmente no PC." });
            }

            _securityPolicy.SetScriptsEnabled(request.Enabled, "host");
            return Ok(new { enabled = _securityPolicy.ScriptsEnabled });
        }
    }

    public sealed class UpdateScriptsPolicyRequest
    {
        public bool Enabled { get; set; }
    }
}
