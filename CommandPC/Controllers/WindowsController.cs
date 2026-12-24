using System;
using System.Collections.Generic;
using Command.Auth;
using Command.Models;
using Command.Services;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Command.Controllers
{
    [ApiController]
    [Authorize(Policy = AuthPolicies.FullControl)]
    [Route("api/windows")]
    [Route("api/v1/windows")]
    public class WindowsController : ControllerBase
    {
        private readonly IWindowManagementService _windowService;

        public WindowsController(IWindowManagementService windowService)
        {
            _windowService = windowService ?? throw new ArgumentNullException(nameof(windowService));
        }

        /// <summary>
        /// Lista janelas visíveis do desktop Windows (excluindo o próprio processo do Command).
        /// </summary>
        [HttpGet]
        public ActionResult<IReadOnlyList<DesktopWindowDto>> ListWindows()
        {
            return Ok(_windowService.ListWindows());
        }

        /// <summary>
        /// Executa uma ação tipada (focus, minimize, maximize, close) em uma janela aberta.
        /// A ação 'close' exige confirmed=true.
        /// </summary>
        [HttpPost("{handle}/action")]
        public ActionResult<WindowActionResultDto> PerformAction(long handle, [FromBody] WindowActionRequest? request)
        {
            if (request == null)
            {
                return BadRequest(new WindowActionResultDto
                {
                    Success = false,
                    Handle = handle,
                    ErrorCode = WindowManagementService.ErrorInvalidAction,
                    ErrorMessage = "O corpo da requisição é obrigatório."
                });
            }

            var result = _windowService.ExecuteAction(handle, request);
            if (result.Success)
            {
                return Ok(result);
            }

            return result.ErrorCode switch
            {
                WindowManagementService.ErrorWindowNotFound => NotFound(result),
                WindowManagementService.ErrorInvalidAction or WindowManagementService.ErrorConfirmationRequired => BadRequest(result),
                _ => StatusCode(StatusCodes.Status422UnprocessableEntity, result)
            };
        }
    }
}
